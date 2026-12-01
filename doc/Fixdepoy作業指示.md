# Fixdepoy 作業指示

対象リポジトリに、変更されたコンポーネントのファイルパスを依存順に表示する GitHub Actions を作る。親が変更を検知して順番を決め、子がファイルパスを1件表示する。今回の作業範囲はログ表示まで。AWS 認証や CloudFormation の適用は追加しない。

各作業は、完了条件を満たしてから次へ進む。段階ごとに、変更ファイルと確認結果が分かる状態にする。文中の VPC・S3・EC2 は例で、実際の名前と依存関係は作業1の調査結果を使う。

## 作業1　コンポーネントと依存関係を調べる

1. 対象リポジトリのテンプレート、既存のデプロイスクリプト、構成メモを探し、対象コンポーネントを一覧にする。
2. コンポーネントごとに、他のコンポーネントから受け取る値を探す。CloudFormation の場合は、テンプレート内の `Parameters`・`Outputs`・`Fn::ImportValue` や、デプロイスクリプトがスタック出力をパラメーターに渡す箇所を確認する。
3. 依存先と、その根拠になるファイル・行または設定名を表に書く。判断がつかない場合は「要確認」とし、担当者に確認する。

| コンポーネント | 先に実行するもの | 根拠 |
| --- | --- | --- |
| EC2 | VPC | 記入例。EC2 が VPC スタックの `VpcId` と `PublicSubnetId` を受け取る |
| S3 | なし | 記入例。対象リポジトリのテンプレートとパラメーター設定を確認して記入する |

**完了条件**　対象コンポーネントと依存先を根拠付きで説明できる。

## 作業2　トリガーファイルと dependency.json を作る

1. `.github/workflows/cfnFIX/` を作る。作業1で確定した名前ごとに `<コンポーネント名>.yaml` を置く。たとえば EC2 なら `EC2.yaml`。ファイルは空またはコメントだけでよい。
2. 同じフォルダに `dependency.json` を作る。`components` にすべての対象を登録し、`depends_on` に作業1で確認した依存先を書く。依存先がない場合は `[]` を書く。

```json
{
  "components": {
    "VPC": { "depends_on": [] },
    "EC2": { "depends_on": ["VPC"] }
  }
}
```

**完了条件**　`python3 -m json.tool .github/workflows/cfnFIX/dependency.json` が成功し、キー名とトリガーファイル名が対応している。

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

1. 親のジョブに `actions/checkout` を追加し、`fetch-depth: 0` を指定する。push 前の SHA は `github.event.before`、push 後の SHA は `github.sha` から取得し、環境変数でスクリプトに渡す。
2. `.github/scriptFIX/plan-fixdepoy.py` を作る。2つの SHA の間を `git diff --name-only` で調べ、`cfnFIX/<名前>.yaml` の変更をコンポーネント名に変換する。設定ファイルは除外する。
3. Python 標準の `json` で設定を読み、`graphlib.TopologicalSorter` で依存順を作る。順序を作ってから変更対象だけに絞り、1行に1件ずつ出力する。未知の依存先や循環を見つけたら、エラーを出して止める。
4. 親のジョブ ID と、スクリプトを実行するステップの `id` をそれぞれ `plan` にする。スクリプトの出力を1行1件のまま、`components<<FIXDEPOY_COMPONENTS_END` と `FIXDEPOY_COMPONENTS_END` で囲んで `GITHUB_OUTPUT` に追記する。ジョブの `outputs.components` を `steps.plan.outputs.components` に結び付ける。0件のときは空文字を出力する。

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

**完了条件**　対象の選択と順序を上の例に相当する差分で確認できる。

## 作業5　ファイルパスを表示する子ワークフローを書く

1. `.github/workflows/Fixdepoy-deploy.yaml` を作る。`workflow_dispatch` に必須の文字列入力 `changed_file` と `request_id` を定義する。`run-name` は `Fixdepoy deploy ${{ inputs.request_id }}` にする。親がこの名前で子を探す。親の環境変数は子に引き継がれないため、値は起動時の入力で渡す。`run-name` は実行一覧の名前で、ジョブやステップの `name` とは別。
2. `deploy` ジョブを作り、入力を環境変数 `CHANGED_FILE` で受け取る。ステップは `printf '%s\n' "$CHANGED_FILE"` とする。子は `permissions: {}` で動かす。
3. 子の定義を検証用リポジトリのデフォルトブランチに置き、Actions 画面から手動起動する。`changed_file` に実際のトリガーファイルのパスを、`request_id` に `manual-test-1` などの確認用文字列を入れる。

**完了条件**　子のログに、入力したファイルパスが1行表示される。

## 作業6　親から子を1件ずつ呼ぶ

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
