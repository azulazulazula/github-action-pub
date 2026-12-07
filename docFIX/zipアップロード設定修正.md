# Fixdepoy の ZIP アップロード設定修正

この文書は S3 配布を共通化した時点の記録です。現在の自動反映と権限は [src-deployフロー.md](src-deployフロー.md) を参照してください。初回 ZIP の手動配置と S3 キーは引き続き使います。

## 何を変えたか

- `.github/workflows/Fixdepoy.yaml` の `plan` は CFN の順序判定を担当する。Lambda と Step Functions のソース差分は `src-deploy` で調べる。
- 実行順は `plan → deploy → src-deploy`。CFN に変更がないときは `deploy` をスキップして配布へ進む。CFN の適用に失敗したときは配布をスキップする。
- Lambda ソースに差分があると、`src-deploy` が `git archive` で `Fixsrc/lambda/` の追跡ファイルを ZIP にまとめる。Lambda の CFN テンプレートだけの変更では ZIP をアップロードしない。
- ZIP の保存先は `s3://798452926315-ap-south-1-fixdepoy-lambda-code/lambda/eiei-mun-lambda.zip`。従来の `lambda/staging/`、`lambda/updates/`、`lambda/releases/` への分割アップロードと既存関数のコード更新は、今回の配布フローから削除した。
- Step Functions は `Fixsrc/stepfunctions/` 直下の追加・更新された JSON を同じバケットの `stepfunctions/<ファイル名>` に配置し、反映先をログに表示する。削除された JSON の S3 オブジェクトは残る。
- `src-deploy` の配布ステップでは「S3バージョニングが有効であるため、対応してください」と表示してから、Lambda、Step Functions の順に該当するファイルを配布する。配布対象がなければ AWS 接続を省く。

## CFN が参照する場所

`.github/workflows/cfnFIX/Lambda.yaml` の `Resources.Function.Properties.Code` を変更した。バケットは既存の `${AWS::AccountId}-${AWS::Region}-fixdepoy-lambda-code`、`S3Key` は `lambda/eiei-mun-lambda.zip`。Lambda の初回作成時は、CFN がこのキーにある ZIP を使う。

## IAM がどう変わったか

`.github/iam/policies/fixdepoy-lambda.json` に `ReadWriteSharedLambdaZip` を追加した。`ra-men-role` に付いた管理ポリシー `EieiMunFixdepoyLambda` を更新すると、下記のキー１件にだけ新しい権限が付く。移行前の処理や既存スタックが参照する ZIP に備え、既存の許可は残した。

| アクション | 用途 |
| --- | --- |
| `s3:PutObject` | `src-deploy` がソース変更後の ZIP を配置する |
| `s3:GetObject` | Lambda の CFN 適用時に ZIP を読み込む |

対象 ARN は `arn:aws:s3:::798452926315-ap-south-1-fixdepoy-lambda-code/lambda/eiei-mun-lambda.zip`。Step Functions の `stepfunctions/*` への書き込みは既存の許可を使う。この変更をマージすると Lambda テンプレートの差分で Fixdepoy が起動するため、マージ前に IAM を反映する。

## 初回作成の手動準備

1. 配布用 S3 バケットを用意し、上記の IAM 変更を反映する。手動でアップロードする AWS ユーザーまたはロールにも対象キーへの `s3:PutObject` が必要。
2. 初回作成に使うコミットをチェックアウトし、リポジトリのルートで下記を実行する。ZIP の直下に `index.py` が入る。
3. ZIP が S3 に置かれたことを確認してから、Lambda の CFN 変更を `main` に入れる。Fixdepoy が固定名スタックのチェンジセットを適用する。初回 ZIP の準備は運用者が担当する。

```powershell
$archive = Join-Path $env:TEMP 'eiei-mun-lambda.zip'
git archive --format=zip --output="$archive" HEAD:Fixsrc/lambda
aws s3 cp "$archive" s3://798452926315-ap-south-1-fixdepoy-lambda-code/lambda/eiei-mun-lambda.zip
```

ZIP が存在しないか権限不足で読み取れない場合は、Lambda の作成に失敗する。キーと権限を確認し、スタックの状態を確認してから再実行する。

### 参考情報 — 初回 ZIP の制限

| 項目 | 現行構成での条件 |
| --- | --- |
| ZIP の中身 | `index.py` を ZIP の直下に置き、`handler` 関数を用意する。`Fixsrc/lambda/` ディレクトリごと包むと `index.handler` を読み込めない。外部ライブラリを使う場合は、Python 3.13 と Lambda の実行環境に対応した依存ファイルも同梱する。 |
| サイズ | ZIP を展開したサイズは、レイヤーやカスタムランタイムも含めて **250 MB 以下**。直接アップロード時の圧縮済み **50 MB** 上限は、今回の S3 経由の配布には適用されない。 |
| S3 と権限 | Lambda と同じリージョン（`ap-south-1`）のバケットに配置する。現行キーは `lambda/eiei-mun-lambda.zip`。CFN の実行に使うロールに、このキーへの `s3:GetObject` が必要。 |
| 初回作成時の版 | `Lambda.yaml` は `S3ObjectVersion` を指定していないので、CFN の適用時点の最新版を使用する。初回作成が完了するまでは同じキーへの再アップロードを待つ。作成後のソース配布では Fixdepoy が今回の `VersionId` を指定する。 |

AWS 公式資料の [Lambda のクォータ](https://docs.aws.amazon.com/lambda/latest/dg/gettingstarted-limits.html)、[Python の ZIP パッケージ](https://docs.aws.amazon.com/lambda/latest/dg/python-package.html)、[CFN の Lambda Code プロパティ](https://docs.aws.amazon.com/AWSCloudFormation/latest/TemplateReference/aws-properties-lambda-function-code.html) を参照。

## ２回目以降の確認方法

1. `Fixsrc/lambda/index.py` の応答メッセージを変えて `main` に入れる。同じキーに新しい ZIP が置かれ、手動で置いた ZIP は S3 の旧バージョンとして残る。S3 の「バージョンを表示」で確認できる。
2. ソース差分だけの場合は S3 配布まで。既存の Lambda は同じキーに新しい ZIP を置いただけでは更新されない。Step Functions の既存ステートマシンへの適用もログ表示まで。
