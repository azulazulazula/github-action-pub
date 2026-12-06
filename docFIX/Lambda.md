# Fixdepoy の Lambda 配布

- Lambda のコードは `Fixsrc/lambda/index.py` に置く。ハンドラーは `index.handler`。
- 初回のみ `.github/workflows/cfnFIX/LambdaArtifacts.yaml` で同一リージョンに保管用 S3 を作成する。バケットは非公開・バージョニング有効で、定期スタック削除の対象に入れない。
- `.github/iam/policies/fixdepoy-lambda.json` を `ra-men-role` に追加する。リージョン、対象スタック、バケットのキー範囲は開発環境に限定している。
- `main` の Fixdepoy を手動起動し、`component=Lambda` を選ぶ。ZIP を `lambda/staging/<スタック名>.zip` に登録し、CloudFormation の CREATE チェンジセットを作成・実行する。
- スタックが `CREATE_COMPLETE` の場合だけ、次の `scipt-deploy` ジョブが同じ ZIP を `lambda/releases/<スタック名>.zip` へコピーする。元の ZIP は Lambda テンプレートが参照するため残す。
- 既存の push トリガーは `cfnFIX` の変更を検出し、チェンジセット作成まで行う。ソースだけの変更による起動と、Lambda 関数の呼び出しトリガーは方式決定後に追加する。
