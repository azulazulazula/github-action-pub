# Fixdepoy 作業指示

対象リポジトリに、変更されたコンポーネントのファイルパスを依存順に表示する GitHub Actions を作る。親が変更を検知して順番を決め、子がファイルパスを1件表示する。今回の作業範囲はログ表示まで。AWS 認証や CloudFormation の適用は追加しない。

各作業は、完了条件を満たしてから次へ進む。段階ごとに、変更ファイルと確認結果が分かる状態にする。文中の VPC・S3・EC2 は例で、実際の名前と依存関係は作業1の調査結果を使う。

## 作業指示とサンプルの対応

| 作業 | 参照する実装例 | 検証用リポジトリで行うこと |
| --- | --- | --- |
| 3 | [SAMPLE3-step3.yaml](../.github/workflows/sample/SAMPLE3-step3.yaml) | 作業2の `cfnFIX/` を用意して、例を `.github/workflows/Fixdepoy.yaml` に置く。 |
| 4 | [SAMPLE3-step4.yaml](../.github/workflows/sample/SAMPLE3-step4.yaml) | 作業3の親を同じパスで更新する。作業2の `cfnFIX/` は使い続け、[計画スクリプトの例](../.github/scriptFIX/plan-fixdepoy.py) を `.github/scriptFIX/plan-fixdepoy.py` に置く。 |
| 5 | [SAMPLE3-step5.yaml](../.github/workflows/sample/SAMPLE3-step5.yaml) | 作業4の親・スクリプト・設定を保ったまま、例を `.github/workflows/Fixdepoy-deploy.yaml` として追加する。子を手動で動かす。 |
| 6 | [完成版の親](../.github/workflows/Fixdepoy.yaml)・[完成版の子](../.github/workflows/Fixdepoy-deploy.yaml) | 作業4の親に `deploy` ジョブを追加する。作業5の子に、計画から1件ずつ渡す。 |

サンプルを試すときは、表の配置先にコピーする。作業3と4は同じ親ファイルの途中版なので、同時に2本置く必要はない。

## 作業1　どれを先に実行するか調べる

1. Fixdepoy で扱うコンポーネントを書き出す。
2. 既存のデプロイ設定を見て、「これを実行する前に、どれが必要か」を各コンポーネントについて確認する。たとえば EC2 が VPC のサブネット ID を使うなら、EC2 の前に VPC が必要。
3. 分からない組み合わせは、見た設定と一緒に「要確認」とメモして担当者に確認する。

**完了条件**　どのコンポーネントを扱うかと、先に必要なコンポーネントが分かる。

## 作業2　トリガーファイルと dependency.json を作る

1. `.github/workflows/cfnFIX/` にコンポーネントごとのトリガーファイルを置く。EC2 なら `EC2.yaml`。中身は空かコメントだけでよい。
2. 同じフォルダに `dependency.json` を作る。各コンポーネントの `depends_on` に、直接必要なものだけを書く。依存先がないと確認できたら `[]` にする。

```json
{
  "components": {
    "VPC": { "depends_on": [] },
    "S3": { "depends_on": [] },
    "EC2": { "depends_on": ["VPC"] }
  }
}
```

この例では、VPC と EC2 が両方変更されたら VPC → EC2 の順。EC2 だけが変更されたら EC2 だけを実行する。`depends_on` は今回変更された対象の順番を決めるために使う。

**完了条件**　`python3 -m json.tool .github/workflows/cfnFIX/dependency.json` が成功し、コンポーネント名が各トリガーファイル名と一致している。

CloudFormation のチェンジセットを作る手順は [docFIX/need.txt](../docFIX/need.txt) を参照。

## 作業3　起動するだけの親ワークフローを書く

1. `.github/workflows/Fixdepoy.yaml` を作る。`name: Fixdepoy` と以下のトリガーを書く。
2. `jobs` に `ubuntu-latest` で動くジョブを1つ作り、ステップは `echo "Fixdepoy started"` の1行にする。

```yaml
on:
  push:
    branches: [main]
    paths:
      - '.github/workflows/cfnFIX/**'
      - '!.github/workflows/cfnFIX/dependency.json'
```

**完了条件**　検証用リポジトリで、トリガーファイルの変更を含む `main` への push でメッセージが出る。`dependency.json` だけを変更した別の push では起動しない。

## 作業4　変更された対象を選び、依存順に並べる

1. **計画スクリプトの入口を作る。** `.github/scriptFIX/plan-fixdepoy.py` を作る。`argparse` で push 前の SHA を `before`、push 後の SHA を `after` として、この順で受け取る。
2. **JSON からコンポーネントを読む。** `.github/workflows/cfnFIX/dependency.json` を `json.loads` で読み、`components` が空でない辞書であることを確認する。各コンポーネントの `depends_on` が既知のコンポーネント名のリストであることも確認する。
3. **ファイル名との対応と依存順を作る。** 各名前から `.github/workflows/cfnFIX/<名前>.yaml` を組み立て、パスからコンポーネント名を引ける辞書を作る。コンポーネント名と `depends_on` の辞書は `graphlib.TopologicalSorter` に渡し、全体の順序を得る。依存が循環していたらエラーにする。
4. **Git から変更パスを取る。** 2つの SHA の間を `git diff --name-only --no-renames -z <before> <after> -- .github/workflows/cfnFIX` で調べ、NUL 区切りでパスに分ける。`before` が40桁のゼロなら `git hash-object -t tree --stdin` に空入力を渡して空のツリー ID を取得し、その ID を比較元にする。
5. **変更された対象だけを残す。** 変更パスを手順3の辞書でコンポーネント名に変換する。`dependency.json` は対象から外す。変更後も存在する未登録ファイルが見つかったら、そのパスを示してエラーにする。手順3で得た依存順から、変更されたコンポーネントだけを残す。
6. **スクリプトの出力を決めて、手元で試す。** 標準出力にコンポーネント名を1行ずつ出す。0件なら何も出力しない。設定の不備や Git コマンドの失敗は標準エラーに理由を出し、終了コードを非ゼロにする。検証用リポジトリのルートで、変更前のコミット ID を BEFORE_SHA、変更後のコミット ID を AFTER_SHA に設定してから、次のコマンドを実行する。期待値は下の表で確認する。

   ```bash
   python3 .github/scriptFIX/plan-fixdepoy.py "$BEFORE_SHA" "$AFTER_SHA"
   ```

7. **親で必要な履歴を取得する。** `Fixdepoy.yaml` の `jobs:` 配下で、作業3のジョブ ID を `plan` にする。そのジョブの最初のステップに `actions/checkout` を置き、`fetch-depth: 0` と `persist-credentials: false` を指定する。
8. **親から計画スクリプトを呼ぶ。** 作業3の echo ステップを外し、checkout の次に `id: plan` のステップを追加する。ステップの `env:` に `BEFORE_SHA: ${{ github.event.before }}` と `AFTER_SHA: ${{ github.sha }}` を設定する。`run: |` に次を置き、ローカルで確認した計画が Actions のログにも表示されることを確認する。

   ```bash
   set -euo pipefail
   python3 .github/scriptFIX/plan-fixdepoy.py "$BEFORE_SHA" "$AFTER_SHA" \
     > "$RUNNER_TEMP/fixdepoy-components.txt"
   {
     printf 'components<<FIXDEPOY_COMPONENTS_END\n'
     cat "$RUNNER_TEMP/fixdepoy-components.txt"
     printf 'FIXDEPOY_COMPONENTS_END\n'
   } >> "$GITHUB_OUTPUT"
   printf 'デプロイ順:\n'
   cat "$RUNNER_TEMP/fixdepoy-components.txt"
   ```

9. **計画をジョブの出力として公開する。** `jobs.plan` の中に、`steps:` と同じ深さで `outputs:` を置く。その下に `components: ${{ steps.plan.outputs.components }}` を書く。作業6ではこの値を `needs.plan.outputs.components` で受け取る。

### 注意　別のジョブに値を渡すときの ID と名前

この構成では `plan` と `deploy` が別のランナーで動く。Bash 変数、`GITHUB_ENV`、`RUNNER_TEMP` のファイルが届く範囲を混同しない。`GITHUB_ENV` は同じジョブの後続ステップ用で、`RUNNER_TEMP` のファイルも別ジョブからは読めない。計画は次の順で値として渡す。

```text
plan のステップが GITHUB_OUTPUT に components を書く
  → plan ジョブの outputs.components に公開する
  → deploy ジョブが needs.plan.outputs.components を読む
  → deploy の env に COMPONENTS として設定し、Bash が "$COMPONENTS" を読む
```

| 記述 | 役割 |
| --- | --- |
| `jobs:` 配下の `plan:` | ジョブ ID。`needs: plan` と `needs.plan.outputs.components` の `plan` が指す |
| `steps:` 配下の `id: plan` | ステップ ID。`steps.plan.outputs.components` の `plan` が指す |
| `name: デプロイ計画を作成` | Actions 画面の表示名。変更しても上の参照は変わらない |
| `components` / `COMPONENTS` | 前者は出力のキー、後者は受け取り側の環境変数名 |

ジョブ ID とステップ ID がどちらも `plan` なのはこの実装で同じ文字列を使っているため。`steps.plan` と `needs.plan` は別のものを参照する。たとえばステップの `id` を `make-plan` に変えたら `steps.make-plan.outputs.components` を更新する。`needs: plan` はそのままでよい。

計画ログに値が出るのに `deploy` がスキップされる場合は、`GITHUB_OUTPUT` に書いたキー、ジョブの `outputs`、受け取り側の `needs` の順に照合する。複数行を渡す場合は開始と終了の区切りが同じかを確認する。2件で試すときは `deploy` 側で一時的に `printf '%s\n' "$COMPONENTS"` を実行し、2行が順番どおり届くところまで確認する。

| 試す差分 | 期待する出力 |
| --- | --- |
| EC2 だけ | 1行目に `EC2` |
| VPC と EC2 | 1行目に `VPC`、2行目に `EC2` |
| 設定ファイルだけを変更して計画スクリプトを直接実行 | 出力なし。親のジョブ出力は空文字 |
| 依存関係が循環する設定を計画スクリプトに渡す | エラー終了 |

**完了条件**　手元で表の結果を確認し、Actions の計画ログでも対象と順番が一致する。ジョブの出力名が components になっていることを確認する。

## 作業5　ファイルパスを表示する子ワークフローを書く

作業4の計画は親に残す。この段階で追加する子は、手動入力を使って単体で確認する。

1. `.github/workflows/Fixdepoy-deploy.yaml` を作る。`workflow_dispatch` に必須の文字列入力 `changed_file` と `request_id` を定義する。`run-name` は `Fixdepoy deploy ${{ inputs.request_id }}` にする。親がこの名前で子を探す。親の環境変数は子に引き継がれないため、値は起動時の入力で渡す。`run-name` は実行一覧の名前で、ジョブやステップの `name` とは別。
2. `deploy` ジョブを作り、入力を環境変数 `CHANGED_FILE` で受け取る。ステップは `printf '%s\n' "$CHANGED_FILE"` とする。子は `permissions: {}` で動かす。
3. 子の定義を検証用リポジトリのデフォルトブランチに置き、Actions 画面から手動起動する。`changed_file` に実際のトリガーファイルのパスを、`request_id` に `manual-test-1` などの確認用文字列を入れる。

**完了条件**　子のログに、入力したファイルパスが1行表示される。

## 作業6　親から子を1件ずつ呼ぶ

作業4の親の `plan` ジョブが出した `components` を、この作業で初めて作業5の子につなぐ。ここまでで、変更検知 → 依存順の計画 → 子の順次起動 → ファイルパスの表示が通る。

1. 親に `deploy` ジョブを追加し、`needs: plan` を設定する。条件を `needs.plan.outputs.components != ''` とし、対象があるときだけジョブを実行する。計画は環境変数 `COMPONENTS` に渡し、Bash で上から1行ずつ読む。
2. 子を起動するジョブに `actions: write` を設定し、`GH_TOKEN` に `github.token` を渡す。1件ごとに親の実行 ID、実行試行番号、連番をハイフンでつなぎ、`request_id` を作る。
3. `gh workflow run Fixdepoy-deploy.yaml` に `--repo "$GITHUB_REPOSITORY"` と `--ref "$GITHUB_REF_NAME"` を指定する。`--raw-field` で `changed_file=.github/workflows/cfnFIX/<名前>.yaml` と `request_id` を渡す。同じ子を再起動せず、次の手順で一覧に現れるのを待つ。
4. `gh run list` で同じリポジトリ、子ワークフロー、ブランチ、イベント `workflow_dispatch` に絞る。`--json databaseId,displayTitle` を指定し、`displayTitle` が `Fixdepoy deploy <request_id>` と完全に一致する1件の `databaseId` を取得する。まだ0件なら2秒おきに最大30回確認する。期限内に見つからない場合や、複数件一致した場合は親を失敗させる。
5. 取得した実行 ID で子の URL を親ログに表示する。`gh run watch <実行ID> --repo "$GITHUB_REPOSITORY" --exit-status` が成功してから次の行へ進む。起動・検索コマンドや子が失敗したら、そこで停止する。

**完了条件**　まず1件で、親ログの実行リンクと子ログのファイルパスを確認する。次に依存関係のある2件を同時に変更し、先の子が完了してから次の子が起動することを確認する。

仕様を確認するページ

- [GitHub Actions のパスフィルター](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/trigger-a-workflow)
- [GitHub Actions のジョブ間の出力](https://docs.github.com/en/actions/how-tos/write-workflows/choose-what-workflows-do/pass-job-outputs)
- [GitHub Actions の複数行出力](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-commands#multiline-strings)
- [gh workflow run](https://cli.github.com/manual/gh_workflow_run)
- [gh run list](https://cli.github.com/manual/gh_run_list)
- [gh run watch](https://cli.github.com/manual/gh_run_watch)
