# CFn タスク定義のイメージ更新手順

初回構築では ECR の `:latest` を参照する。初回の差し替えで `@sha256:<ダイジェスト>` に固定し、次回以降はデプロイするイメージのダイジェストを指定する。

| タイミング | タスク定義の `Image` に設定される値 |
| --- | --- |
| 初回構築 | `<ECRリポジトリURI>:latest` |
| 最初の差し替え | `<ECRリポジトリURI>@sha256:<今回のダイジェスト>` |
| 次回以降 | `<ECRリポジトリURI>@sha256:<次回のダイジェスト>` |

## 1. ECR で対象イメージを特定する

1. コンテナのイメージ push ワークフローが成功したことを確認する。
2. 該当する実行の **Summary** にある **Image digest** の `sha256:...` をコピーする。
3. Summary を使えない場合は、ECR コンソールで対象リポジトリを開き、今回の push で付いた実行固有タグのイメージから **Image digest** をコピーする。初回の `latest` が指しているイメージをそのまま固定する場合は、`latest` の行のダイジェストをコピーする。

`latest` はタグ名で、更新される条件は push ワークフローの運用によって決まる。新しく push した別バリアントを投入する場合は、その実行のダイジェストを使う。

## 2. CFn 経由でタスク定義を更新する

1. 更新前に ECS サービスの **デプロイ** タブで、現在稼働しているタスク定義のリビジョンとコンテナのイメージ参照を控える。
2. インフラ用リポジトリの **Actions** → **AWS インフラをデプロイ** → **Run workflow** を開く。
3. ブランチは `main`、`resource` は `ecs`、`circuit_breaker_mode` は `enabled` を選ぶ。
4. `image_digest` に `sha256:` に続く64桁の16進文字を入力して実行する。ここに入力するのはダイジェストだけ。完全な URI の `@` とリポジトリ URI はワークフローが付ける。空欄にすると `:latest` を参照するため、ダイジェスト固定時は必ず入力する。

ワークフローは指定ダイジェストが ECR にあることを確認し、完全な URI を CFn の `ImageUri` パラメータとして渡す。CFn テンプレート の `TaskDefinition.Properties.ContainerDefinitions` にある対象コンテナの `Image` がこの値を使用する。イメージ参照が変われば、CFn が新しいタスク定義リビジョンを登録し、ECS サービスの参照先も更新する。この構成では、イメージ更新のたびにテンプレートへダイジェストを書き込む必要はない。

## 3. 反映を確認する

1. Actions の実行が成功し、CloudFormation の ECS スタックが `UPDATE_COMPLETE` になったことを確認する。
2. CFn スタックの **出力** の `TaskDefinitionArn` と、ECS サービスが参照しているタスク定義 ARN が一致することを確認する。新しいリビジョンを開き、対象コンテナのイメージが指定した `@sha256:...` を参照していることを確認する。
3. ECS の該当デプロイが `SUCCESSFUL` となり、本番側のターゲットが正常であることを確認する。ロールバックした場合は、CFn が `UPDATE_ROLLBACK_COMPLETE` となり、元のリビジョンとイメージで稼働していることを確認する。

## 根拠資料

- イメージ参照の形式は **Container definitions** の `image` を参照。[Amazon ECS タスク定義パラメータ](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/task_definition_parameters.html)
- ECR で確認する値は **Output** の `imageDetails.imageDigest` を参照。[AWS CLI describe-images](https://docs.aws.amazon.com/cli/latest/reference/ecr/describe-images.html)
- コンテナ定義変更時の更新動作は **Properties** の `ContainerDefinitions` を参照。[CloudFormation AWS::ECS::TaskDefinition](https://docs.aws.amazon.com/AWSCloudFormation/latest/TemplateReference/aws-resource-ecs-taskdefinition.html#cfn-ecs-taskdefinition-containerdefinitions)
