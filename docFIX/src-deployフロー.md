# Fixdepoy の src-deploy フロー

```mermaid
flowchart TD
    A["main にソース変更を反映"] --> B["plan で CFN の対象を判定"]
    B --> C["deploy が成功、または CFN 対象なし"]
    C --> D["src-deploy が Git の差分を確認"]
    D --> E{"配布対象あり？"}
    E -->|なし| F["終了"]
    E -->|あり| G["AWS に OIDC で接続"]
    G --> H{"Lambda に差分あり？"}
    H -->|あり| I["Python ソースを ZIP 化 → S3 に保存 → VersionId 指定で Lambda 更新"]
    I --> J{"Step Functions に差分あり？"}
    H -->|なし| J
    J -->|あり| K["JSON を S3 に保存 → 同じ VersionId から取得 → ステートマシンを更新"]
    K --> L["対象と VersionId を Actions サマリーに記録"]
    J -->|なし| L
```

## 配置先と反映先

| 対象 | Git の配置先 | S3 キー | AWS の反映先 |
| --- | --- | --- | --- |
| Lambda | `Fixsrc/lambda/index.py` と同じディレクトリの追跡ファイル | `lambda/eiei-mun-lambda.zip` | 関数 `eiei-mun-lambda` |
| Step Functions | `Fixsrc/stepfunctions/eiei-mun-stepfunctions.asl.json` | `stepfunctions/eiei-mun-stepfunctions.asl.json` | ステートマシン `eiei-mun-stepfunctions` |

Lambda はワークフローの `git archive` で ZIP にする。Step Functions は `<ステートマシン名>.asl.json` の名前で置き、追加・更新された定義を反映する。反映は `main` への push で起動する。S3 への手動アップロードは、Lambda の初回作成に必要な ZIP を置く用途に使う。

## バージョニング付き S3 と IAM

- CFN は `.github/workflows/cfnFIX/LambdaArtifacts.yaml`。非公開・暗号化・保持が設定された共用バケットの `VersioningConfiguration.Status` を `Enabled` とする。AWS で使うスタック名は `eiei-mun-lambda-artifacts`。
- 同じキーへの上書きで新しい S3 バージョンが作られる。VersionId の取得に失敗したら、対象のサービス更新へ進まない。更新に失敗した場合もアップロード済みの版は S3 に残る。Lambda の更新は `function-updated-v2` で成功を待つ。
- `ra-men-role` の `EieiMunFixdepoyLambda` に、共通 ZIP の `s3:GetObjectVersion` と固定名関数の `lambda:UpdateFunctionCode` を追加する。
- `EieiMunFixdepoyStepFunctions` に、定義 JSON の `s3:GetObjectVersion` と対象ステートマシンの `states:UpdateStateMachine` を追加する。現行 AWS 環境では同じ管理ポリシーにある `fixdepoy-cfn.json` の権限も維持する。
- AWS で既存関数・ステートマシンを作成し、IAM を反映してからソース変更をマージする。AWS への反映確認では、Actions サマリーに出る S3 VersionId と反映先を照合する。
