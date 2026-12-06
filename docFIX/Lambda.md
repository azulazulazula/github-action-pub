# Fixdepoy の Lambda 配布

- Lambda のコードは `Fixsrc/lambda/index.py` に置く。ハンドラーは `index.handler`。
- 初回のみ `.github/workflows/cfnFIX/LambdaArtifacts.yaml` で同一リージョンに保管用 S3 を作成する。バケットは非公開・バージョニング有効で、定期スタック削除の対象に入れない。
- `.github/iam/policies/fixdepoy-lambda.json` を `ra-men-role` に追加する。リージョン、対象スタック、バケットのキー範囲は開発環境に限定している。
- `main` の Fixdepoy を手動起動し、`component=Lambda` を選ぶ。ZIP を `lambda/staging/<スタック名>.zip` に登録し、CloudFormation の CREATE チェンジセットを作成・実行する。
- スタックが `CREATE_COMPLETE` の場合だけ、次の `scipt-deploy` ジョブが同じ ZIP を `lambda/releases/<スタック名>.zip` へコピーする。元の ZIP は Lambda テンプレートが参照するため残す。
- 成功したリリースの Actions サマリーに HTTPS の Function URL を表示する。認証は `AWS_IAM`。呼び出し側には `lambda:InvokeFunctionUrl` と `lambda:InvokeFunction` を付与し、SigV4 で署名してアクセスする。

## 既存 Lambda のコード更新

GitHub Actions の `dev` 環境に以下の変数を設定し、リポジトリ内の Lambda 用 IAM ポリシーを `ra-men-role` に反映する。関数の作り直しなどで対象を切り替える場合は、変数とポリシーの `UpdateExistingLambdaCode` の ARN を揃える。

| 変数 | 開発環境の値 |
| --- | --- |
| `FIXDEPOY_LAMBDA_FUNCTION` | `eiei-mun-lambda-20261206034718` |
| `FIXDEPOY_LAMBDA_CODE_BUCKET` | `798452926315-ap-south-1-fixdepoy-lambda-code` |

1. `main` への push で `Fixsrc/lambda/` に差分があると、`lambda-deploy` が起動する。
2. ソースを ZIP にして S3 の `lambda/updates/` に保存し、そのオブジェクトのバージョンを指定して既存関数のコードを更新する。アクセス先の Function URL はそのまま使える。
3. 更新が成功したら、同じバージョンの ZIP を `lambda/releases/updates/` にコピーする。

CFN テンプレートの差分は従来どおり `deploy` がチェンジセットにする。ソースと CFN の両方に差分があれば、それぞれのジョブが独立して動く。Step Functions のソース配布を追加する場合も、対象パスの差分を判定して専用ジョブにつなげられる。
