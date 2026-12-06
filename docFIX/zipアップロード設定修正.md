# Fixdepoy の ZIP アップロード設定修正

## 何を変えたか

- `.github/workflows/Fixdepoy.yaml` の `plan` は CFN の順序判定を担当する。Lambda と Step Functions のソース差分は `src-deploy` で調べる。
- Lambda ソースまたは Lambda の CFN テンプレートに差分があると、`git archive` で `Fixsrc/lambda/` の追跡ファイルを ZIP にまとめる。手動で ZIP を作ってリポジトリに置く必要はない。
- ZIP の保存先は `s3://798452926315-ap-south-1-fixdepoy-lambda-code/lambda/eiei-mun-lambda.zip`。従来の `lambda/staging/`、`lambda/updates/`、`lambda/releases/` への分割アップロードと既存関数のコード更新は、今回の配布フローから削除した。
- Step Functions は `Fixsrc/stepfunctions/` 直下の追加・更新された JSON を同じバケットの `stepfunctions/<ファイル名>` に配置し、反映先をログに表示する。削除された JSON の S3 オブジェクトは残る。
- アップロードが成功すると「S3バージョニングが有効であるため、対応してください」とログに表示する。配布対象がなければ `src-deploy` の AWS 接続を省く。

## CFN が参照する場所

`.github/workflows/cfnFIX/Lambda.yaml` の `Resources.Function.Properties.Code` を変更した。バケットは既存の `${AWS::AccountId}-${AWS::Region}-fixdepoy-lambda-code`、`S3Key` は `lambda/eiei-mun-lambda.zip`。`deploy` は `src-deploy` の成功後に実行されるので、Lambda の CREATE チェンジセットを適用する時点で ZIP が置かれている。配布用バケットは事前に作成しておく。

## IAM がどう変わったか

`.github/iam/policies/fixdepoy-lambda.json` に `ReadWriteSharedLambdaZip` を追加した。`ra-men-role` に付いた管理ポリシー `EieiMunFixdepoyLambda` を更新すると、下記のキー１件にだけ新しい権限が付く。移行前の処理や既存スタックが参照する ZIP に備え、既存の許可は残した。

| アクション | 用途 |
| --- | --- |
| `s3:PutObject` | `src-deploy` が共通 ZIP を配置する |
| `s3:GetObject` | Lambda の CFN 適用時に共通 ZIP を読み込む |

対象 ARN は `arn:aws:s3:::798452926315-ap-south-1-fixdepoy-lambda-code/lambda/eiei-mun-lambda.zip`。Step Functions の `stepfunctions/*` への書き込みは既存の許可を使う。この変更をマージすると Lambda テンプレートの差分で Fixdepoy が起動するため、マージ前に IAM を反映する。

## 初回と２回目の確認方法

1. 初回は固定キーに ZIP の最初のバージョンが作られる。固定名スタックが存在せず、Lambda の CFN が今回の対象なら、CREATE チェンジセットの適用時にこの ZIP が使われる。
2. ２回目は `Fixsrc/lambda/index.py` の応答メッセージを変えて push する。同じキーに新しい ZIP が置かれ、以前の ZIP は S3 の旧バージョンとして残る。S3 の「バージョンを表示」で２件を確認できる。
3. ソース差分だけの場合は S3 配布まで。既存の Lambda は同じキーに新しい ZIP を置いただけでは更新されない。Step Functions の既存ステートマシンへの適用もログ表示まで。
