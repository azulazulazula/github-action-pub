# Fixdepoy の src-deploy フロー

現在は変更されたソースを S3 にコピーし、成功後に「バージョニング対応」と表示する。バケットのバージョニングは有効。VersionId を使った既存 Lambda と Step Functions の自動更新は、ワークフロー内にコメントとして残している。

```mermaid
flowchart TD
    A["main にソース変更を反映"] --> B["plan で CFN の対象を判定"]
    B --> C["deploy が成功、または CFN 対象なし"]
    C --> D["src-deploy が Git の差分を確認"]
    D --> E{"配布対象あり？"}
    E -->|なし| F["終了"]
    E -->|あり| G["AWS に OIDC で接続"]
    G --> H{"Lambda に差分あり？"}
    H -->|あり| I["Python ソースを ZIP 化し S3 に保存"]
    I --> J{"Step Functions に差分あり？"}
    H -->|なし| J
    J -->|あり| K["追加・更新された JSON を S3 に保存"]
    K --> L["バージョニング対応と表示"]
    J -->|なし| L
```

## 配置先と反映先

| 対象 | Git の配置先 | S3 キー | AWS の反映先 |
| --- | --- | --- | --- |
| Lambda | `Fixsrc/lambda/index.py` と同じディレクトリの追跡ファイル | `lambda/eiei-mun-lambda.zip` | 関数 `eiei-mun-lambda` |
| Step Functions | `Fixsrc/stepfunctions/<ファイル名>.json` | `stepfunctions/<ファイル名>.json` | `STEPFUNCTIONS_STATE_MACHINE` で指定したステートマシン |

Lambda はワークフローの `git archive` で ZIP にする。Step Functions の定義名は運用で決め、指定ディレクトリ直下で追加・更新された JSON をコピーする。配布は `main` への push で起動する。Lambda の初回作成で使う手動 ZIP のサイズ、構成、配置条件は [初回 ZIP の制限](zipアップロード設定修正.md#参考情報--初回-zip-の制限) を参照する。

## パスの変更

`Fixdepoy.yaml` の先頭にある `env` で設定する。ディレクトリとプレフィックスの末尾に `/` は付けない。

| 変数 | 初期値 |
| --- | --- |
| `LAMBDA_SOURCE_DIR` | `Fixsrc/lambda` |
| `LAMBDA_S3_KEY` | `lambda/eiei-mun-lambda.zip` |
| `STEPFUNCTIONS_SOURCE_DIR` | `Fixsrc/stepfunctions` |
| `STEPFUNCTIONS_S3_PREFIX` | `stepfunctions` |
| `STEPFUNCTIONS_STATE_MACHINE` | `eiei-mun-stepfunctions` |
| `CODE_BUCKET` | `798452926315-ap-south-1-fixdepoy-lambda-code` |

- `Fixsrc/` の下でソースを移す場合は、対応するディレクトリ変数を変更する。`Fixsrc/` の外に移す場合は、`on.push.paths` にも新しいパスを追加する。
- Lambda の Python ファイルは、関数に設定したハンドラー名に合わせる。現行のハンドラーは `index.handler` なので、`LAMBDA_SOURCE_DIR` の直下に `index.py` を置く。配布処理ではファイル名を検査しない。`STEPFUNCTIONS_SOURCE_DIR` では直下の `.json` が対象で、ファイル名は運用で決める。
- バケットや S3 キーを変更する場合は、IAM ポリシーの対象 ARN を揃える。Lambda の初回作成でも新しい場所を使う場合は、`Lambda.yaml` の `Code.S3Bucket` と `Code.S3Key` および初回 ZIP の配置先も揃える。
- Step Functions の反映先を変える場合は、`STEPFUNCTIONS_STATE_MACHINE` と IAM の `states:UpdateStateMachine` が許可するステートマシン ARN を揃える。

## バージョニング付き S3 と自動反映を再開するときの IAM

- CFN は `.github/workflows/cfnFIX/LambdaArtifacts.yaml`。非公開・暗号化・保持が設定された共用バケットの `VersioningConfiguration.Status` を `Enabled` とする。AWS で使うスタック名は `eiei-mun-lambda-artifacts`。
- VersionId の取得に失敗したら、対象のサービス更新へ進まない。更新に失敗した場合もアップロード済みの版は S3 に残る。Lambda の更新は `function-updated-v2` で成功を待つ。
- `ra-men-role` の `EieiMunFixdepoyLambda` に、共通 ZIP の `s3:GetObjectVersion` と固定名関数の `lambda:UpdateFunctionCode` を追加する。
- 定義の自動反映を再開する場合は、`EieiMunFixdepoyStepFunctions` の `s3:GetObjectVersion` を実際に使う JSON のキーに合わせる。対象ステートマシンの `states:UpdateStateMachine` と、同じ管理ポリシーにある `fixdepoy-cfn.json` の権限も維持する。S3 コピーには既存の `s3:PutObject` を使う。
- AWS で既存関数・ステートマシンを作成し、IAM を反映してからソース変更をマージする。AWS への反映確認では、Actions サマリーに出る S3 VersionId と反映先を照合する。

## 参考情報 — 同じ S3 キーに再アップロードした場合

たとえば `lambda/eiei-mun-lambda.zip` に初回の ZIP を置き、その後に Fixdepoy が新しい ZIP を置くと、キーは同じまま S3 に２つの版が残る。

| 操作 | バージョン指定なしで取得 | 旧バージョン |
| --- | --- | --- |
| 初回 ZIP をアップロード | 最初の ZIP（例 `v1`） | なし |
| 同じキーに２回目の ZIP をアップロード | ２回目の ZIP（例 `v2`） | `v1` は VersionId を指定して取得できる |

`v1` と `v2` は説明用で、実際の VersionId は S3 が発行する。Step Functions の JSON も同じ動作になる。S3 コンソールで対象キーの「バージョンを表示」を開くと、新旧の版を確認できる。 [S3 バージョニングの動作](https://docs.aws.amazon.com/AmazonS3/latest/userguide/versioning-workflows.html)

コメントに残した自動反映処理は、その実行でアップロードした VersionId を Lambda のコード更新に渡す。Step Functions には、同じ VersionId で S3 から取り出した JSON を渡す。再開後は、Actions サマリーの VersionId と S3 上の版を照合できる。

S3 コンソールから同じキーへ手動アップロードした場合も、新しい版が作られる。現在の Fixdepoy で確認できるのはコピーの成否までで、Lambda と Step Functions の稼働中の定義やコードは別途確認する。
