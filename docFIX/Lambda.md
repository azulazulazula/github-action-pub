# Fixdepoy の Lambda 配布

- Lambda のコードは `Fixsrc/lambda/index.py` に置く。ハンドラーは `index.handler`。
- 初回のみ `.github/workflows/cfnFIX/LambdaArtifacts.yaml` で同一リージョンに保管用 S3 を作成する。バケットは非公開・バージョニング有効で、定期スタック削除の対象に入れない。
- `.github/iam/policies/fixdepoy-lambda.json` を `ra-men-role` に追加する。リージョン、対象スタック、バケットのキー範囲は開発環境に限定している。
- 初回作成前に運用者が ZIP を `lambda/eiei-mun-lambda.zip` に配置する。`main` への push で Lambda の CFN テンプレートに差分があると、`deploy` が固定名 `eiei-mun-lambda` のスタックへチェンジセットを適用する。CREATE 時は適用前に ZIP へアクセスできるか確認する。
- チェンジセットの適用後、Function URL は CloudFormation スタックの出力で確認できる。認証は `AWS_IAM`。呼び出し側には `lambda:InvokeFunctionUrl` と `lambda:InvokeFunction` を付与し、SigV4 で署名してアクセスする。

## Lambda ソースの配布

`Fixsrc/lambda/` に変更があれば、`src-deploy` がソースを ZIP にして同じ S3 キーに配置する。CFN が対象なら適用完了後、ソースだけが対象なら計画後に配布する。既存関数のコード反映には別途コード更新が必要。初回の手動手順、S3 の参照先、IAM の詳細は [zipアップロード設定修正.md](zipアップロード設定修正.md) を参照。
