# Fixdepoy の Lambda 配布

- Lambda のコードは `Fixsrc/lambda/index.py` に置く。ハンドラーは `index.handler`。
- 初回のみ `.github/workflows/cfnFIX/LambdaArtifacts.yaml` で同一リージョンに保管用 S3 を作成する。バケットは非公開・バージョニング有効で、定期スタック削除の対象に入れない。
- `.github/iam/policies/fixdepoy-lambda.json` を `ra-men-role` に追加する。リージョン、対象スタック、バケットのキー範囲は開発環境に限定している。
- `main` への push で Lambda の CFN テンプレートに差分があると、`src-deploy` が ZIP を `lambda/eiei-mun-lambda.zip` に配置し、その後に `deploy` が固定名 `eiei-mun-lambda` のスタックへチェンジセットを適用する。
- チェンジセットの適用後、Function URL は CloudFormation スタックの出力で確認できる。認証は `AWS_IAM`。呼び出し側には `lambda:InvokeFunctionUrl` と `lambda:InvokeFunction` を付与し、SigV4 で署名してアクセスする。

## Lambda ソースの配布

`Fixsrc/lambda/` の変更だけなら、ソースを ZIP にして同じ S3 キーに配置する。既存関数のコード反映には別途コード更新が必要。S3 の参照先と IAM の詳細は [zipアップロード設定修正.md](zipアップロード設定修正.md) を参照。
