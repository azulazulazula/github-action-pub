# Fixdepoy の Lambda 配布

- Lambda のコードは `Fixsrc/lambda/index.py` に置く。ハンドラーは `index.handler`。
- 初回のみ `.github/workflows/cfnFIX/LambdaArtifacts.yaml` で同一リージョンに保管用 S3 を作成する。バケットは非公開・バージョニング有効で、定期スタック削除の対象に入れない。
- `.github/iam/policies/fixdepoy-lambda.json` を `ra-men-role` に追加する。リージョン、対象スタック、バケットのキー範囲は開発環境に限定している。
- 初回作成前に運用者が ZIP を `lambda/eiei-mun-lambda.zip` に配置する。`main` への push で Lambda の CFN テンプレートに差分があると、`deploy` が固定名 `eiei-mun-lambda` のスタックへチェンジセットを適用する。
- チェンジセットの適用後、Function URL は CloudFormation スタックの出力で確認できる。認証は `AWS_IAM`。呼び出し側には `lambda:InvokeFunctionUrl` と `lambda:InvokeFunction` を付与し、SigV4 で署名してアクセスする。

## Lambda ソースの配布

`Fixsrc/lambda/` に変更があれば、`src-deploy` がソースを ZIP にして同じ S3 キーに配置する。CFN が対象なら適用完了後、ソースだけが対象なら計画後に配布する。VersionId を使った既存関数への反映はコメントアウトしている。初回の手動手順と S3 の参照先は [zipアップロード設定修正.md](zipアップロード設定修正.md)、配布の手順は [src-deployフロー.md](src-deployフロー.md) を参照。
