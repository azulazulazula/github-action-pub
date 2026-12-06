# Fixdepoy の Lambda 配布

- Lambda のコードは `Fixsrc/lambda/index.py` に置く。ハンドラーは `index.handler`。
- 初回のみ `.github/workflows/cfnFIX/LambdaArtifacts.yaml` で同一リージョンに保管用 S3 を作成する。バケットは非公開・バージョニング有効で、定期スタック削除の対象に入れない。
- `.github/iam/policies/fixdepoy-lambda.json` を `ra-men-role` に追加する。リージョン、対象スタック、バケットのキー範囲は開発環境に限定している。
- `main` への push で Lambda の CFN テンプレートに差分があると、`deploy` が固定名 `eiei-mun-lambda` のスタックへチェンジセットを適用する。新規作成時は初期 ZIP を `lambda/staging/eiei-mun-lambda.zip` に登録する。
- チェンジセットの適用後、Function URL は CloudFormation スタックの出力で確認できる。認証は `AWS_IAM`。呼び出し側には `lambda:InvokeFunctionUrl` と `lambda:InvokeFunction` を付与し、SigV4 で署名してアクセスする。

## 既存 Lambda のコード更新

`Fixdepoy.yaml` の `src-deploy` で以下の値を `env` に定義する。関数を切り替える場合は、`FUNCTION_NAME` と `ra-men-role` の Lambda 用 IAM ポリシーにある `UpdateExistingLambdaCode` の ARN を揃える。

| 変数 | 開発環境の値 |
| --- | --- |
| `FUNCTION_NAME` | `eiei-mun-lambda-20261206034718` |
| `CODE_BUCKET` | `798452926315-ap-south-1-fixdepoy-lambda-code` |

1. `main` への push で `Fixsrc/lambda/` に差分があると、`src-deploy` で Lambda の更新処理が動く。
2. ソースを ZIP にして S3 の `lambda/updates/` に保存し、そのオブジェクトのバージョンを指定して既存関数のコードを更新する。アクセス先の Function URL はそのまま使える。
3. 更新が成功したら、同じバージョンの ZIP を `lambda/releases/updates/` にコピーする。

CFN テンプレートの差分は `deploy` がチェンジセットで適用する。ソースと CFN の両方に差分があれば、それぞれのジョブが独立して動く。ソースの配布先は `FUNCTION_NAME` で指定する。
