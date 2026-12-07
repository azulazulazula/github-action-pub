# Fixdepoy 再実装用 AI 指示書

この文書を別の AI に渡し、対象リポジトリと AWS 環境を指定してください。以下はそのまま使える実装プロンプトです。

## 実装プロンプト

対象リポジトリに GitHub Actions の `Fixdepoy` を実装してください。CloudFormation のテンプレート変更を依存順に適用し、Lambda と Step Functions のソース変更を、S3 に保存した版を使って既存リソースへ反映するワークフローです。

### 1. 既存環境を確認する

1. リポジトリの CFN テンプレート、ワークフロー、AWS OIDC 設定、配布バケットの管理スタックを確認する。AWS アカウント、リージョン、OIDC ロール、対象関数名、ステートマシン名、S3 バケット名は実装先の値を使う。
2. CFN テンプレートごとに、他のスタックの出力・エクスポートや、先に作成されるリソースの ID を参照している箇所を確認する。コンポーネント名と直接依存先を `dependency.json` の `components.<名前>.depends_on` に記録する。依存先がない場合は空配列を使う。
3. 配布元と配布先を `Fixdepoy.yaml` 先頭の `env` にまとめる。下記のパスを初期値とし、移設先に合わせて設定する。

| 変数 | パス・値の例 |
| --- | --- |
| `LAMBDA_SOURCE_DIR` | `Fixsrc/lambda` |
| `LAMBDA_S3_KEY` | `lambda/eiei-mun-lambda.zip` |
| `STEPFUNCTIONS_SOURCE_DIR` | `Fixsrc/stepfunctions` |
| `STEPFUNCTIONS_S3_PREFIX` | `stepfunctions` |
| `CODE_BUCKET` | 対象環境の同一リージョンにあるバージョニング付きバケット |
| `STEPFUNCTIONS_STATE_MACHINE` | `eiei-mun-stepfunctions`。ファイル名で反映先を決めない運用を使う場合 |

### 2. 起動条件とジョブを作る

1. `main` への push で、`.github/workflows/cfnFIX/**` または `Fixsrc/**` が変わった場合に起動する。`dependency.json` だけの変更は起動対象から除く。ソースを `Fixsrc/` の外に置く場合はパスフィルターも変更する。
2. ワークフローは `plan → deploy → src-deploy` の順にする。別々の実行が固定名スタックや同一 S3 キーを同時に変更しないよう、ワークフロー単位で `concurrency` を設定し、順番待ちさせる。
3. `plan` は push 前後の Git の差分を取得し、変更された CFN だけを `.github/workflows/cfnFIX/dependency.json` に基づいて並べる。追加・変更された項目が未登録ならエラーにする。依存先にも差分がある場合だけ、依存先を先に実行する。順序判定は `.github/scriptFIX/plan-fixdepoy.py` に置き、Python 標準ライブラリで JSON を読む。CFN の対象一覧をステップ出力に書き、ジョブ出力に対応付けて `deploy` に渡す。
4. `deploy` は CFN 対象が０件の場合にスキップする。`src-deploy` は `plan` が成功し、`deploy` が成功または対象なしでスキップされた場合に進む。CFN の失敗やワークフローのキャンセル時はソース反映を止める。

### 3. CFN の変更を適用する

1. スタック名は `eiei-mun-<リソース>` に固定する。既存の配布バケットは `eiei-mun-lambda-artifacts` など、実際に所有しているスタック名を使う。チェンジセット名は `<スタック名>-YYYYMMDDhhmmss` とし、UTC を使用する。
2. スタックがなければ `CREATE`、更新可能な既存スタックがあれば `UPDATE` を選ぶ。CREATE の未適用チェンジセットだけがある `REVIEW_IN_PROGRESS` は CREATE として扱う。権限エラーは「スタックなし」と判定しない。`ROLLBACK_COMPLETE` など、更新できない状態はエラーとして報告する。
3. 各チェンジセットを作成して準備完了を待ち、適用後にスタックの作成・更新完了を待つ。UPDATE で差分がない場合は次へ進む。失敗した場合は後続の CFN とソース反映を止める。
4. Lambda の初回作成前は、運用者が ZIP を CFN の `Code.S3Bucket` と `Code.S3Key` が指す場所に置く。現行のハンドラーは `index.handler` なので、ZIP 直下に `index.py` を入れる。初回 ZIP の自動アップロードや事前確認コマンドはワークフローに追加しない。

### 4. ソース差分を S3 に保存して反映する

1. `src-deploy` で Git の差分を確認する。Lambda は指定ディレクトリ内の差分、Step Functions は指定ディレクトリ直下で追加・更新された JSON を対象にする。配布対象がある場合だけ OIDC 認証を行う。OIDC は AWS 操作を行うジョブごとに設定する。
2. 配布用 S3 は CFN で `VersioningConfiguration.Status: Enabled`、暗号化、公開アクセスブロック、保持を設定する。既存バケットが管理されている場合はそのスタックを再利用する。S3 の通常の取得では同じキーの最新版が返り、過去の版は VersionId で取得できる。
3. **Lambda** は、Git 管理下のソース一式を `git archive` で ZIP にする。固定の S3 キーに PUT して VersionId を受け取り、`update-function-code` に `--s3-object-version` で渡す。続けて `function-updated-v2` で完了を待つ。
4. **Step Functions** は、変更された ASL JSON を `<S3 プレフィックス>/<ファイル名>` に PUT する。その VersionId で S3 から取得した定義を `update-state-machine` に渡す。ファイル名を運用で決める場合は `STEPFUNCTIONS_STATE_MACHINE` を反映先とし、対象 JSON が２件以上ならアップロード前に停止する。マージ済みの #125 と同じ命名方式を使う場合は、`<ステートマシン名>.asl.json` から対象名を取得する。
5. VersionId が空、`None`、`null` ならエラーにする。反映先、S3 キー、使用した VersionId を Actions サマリーに記録する。ソース反映は Git の push をきっかけに行う。
6. IAM は固定名スタックのチェンジセット操作、対象の S3 キーへの `PutObject` と `GetObjectVersion`、Lambda の初回作成で使う ZIP の `GetObject`、対象リソースの更新と必要な参照に絞る。既存ポリシーを更新する際は、他の構成で使用中の許可を確認する。パス変更時は CFN の参照先と IAM の対象 ARN を揃える。

### 5. 検証して成果物を提出する

| ケース | 期待する結果 |
| --- | --- |
| CFN の新規・更新・差分なし | CREATE／UPDATE の選択と適用、変更なしのスキップを確認できる |
| Lambda ソースだけ変更 | CFN をスキップし、同じキーに新しい ZIP バージョンを保存する。Lambda のコードハッシュがその ZIP と一致し、テスト呼び出しが新しい応答を返す |
| Step Functions の定義だけ変更 | CFN をスキップし、今回 S3 に保存したバージョンの JSON がステートマシンの定義と一致する |
| CFN とソースを同時変更 | CFN 適用の完了後にソースを反映する。CFN が失敗した場合はソースを反映しない |
| VersionId が取得できない | サービス更新 API を呼ぶ前にエラーになる |

ワークフロー、依存関係 JSON、必要な CFN と IAM ポリシー、サンプルソース、設定手順を提出する。ワークフローの実行順と初回 ZIP の手動手順は Markdown で説明する。ローカルの検証と AWS の実機確認を区別して報告する。AWS リソースや IAM の変更、PR のマージは依頼で許可された範囲で行う。

## 元の実装で参照できるもの

- [Fixdepoy の仕様](仕様.md) と [src-deploy のフロー](src-deployフロー.md)
- [初回 ZIP の配置手順](zipアップロード設定修正.md)
- [Step Functions 反映の実行結果](https://github.com/azulazulazula/github-action-pub/actions/runs/47838236584)
- [Lambda 自動更新の実行結果](https://github.com/azulazulazula/github-action-pub/actions/runs/47842224863)
