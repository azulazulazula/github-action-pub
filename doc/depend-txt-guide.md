# depend.txt の使い方

[depend.txt](../depend.txt) は、親が使う変更検知・依存順と、本番の子が使うスタック・パラメーターを管理します。[PR から後続ワークフローまでの処理](parent-workflow-design.md) も参照してください。

## 共通ルール

各行の列は | で区切ります。列の前後の空白は除去され、空行と行頭が # のコメントは無視されます。サービス名は VPC、ECS、LAMBDA のように英大文字で統一し、数字を使う場合は先頭を英字にします。

## [services] 変更検知と実行順

親が読みます。1行に1サービスを登録します。

~~~text
# サービス名 | 監視パス | 依存先
VPC | .github/workflows/cfm/vpc/** | -
ECS | .github/workflows/cfm/ecs/**,src/ecs/** | VPC
~~~

| 列 | 記載ルールと意味 |
| --- | --- |
| サービス名 | 一意の名前。親から子の service_name に渡る。 |
| 監視パス | リポジトリルートからのパスまたはパターン。複数はカンマ区切り。親の起動対象である .github/workflows/cfm/** または src/** の下に監視対象を置く。 |
| 依存先 | 前提サービスを記載する。複数はカンマ区切り、依存なしは -。依存先は [services] に登録し、循環させない。 |

直接変更されたサービスだけを選び、その中で依存先を先にします。順序に制約がなければ記載順を使います。S3 だけ変更なら S3 のみ、S3 と Lambda の両方なら S3 → LAMBDA です。Lambda だけ変更した場合は、参照先の S3 スタックやバケットを先に用意しておきます。

## [stacks] サービスで適用するスタック

本番の子が読みます。同じサービスに複数行がある場合は、上から順に適用します。

~~~text
# サービス | 複数スタックがある場合の接尾辞 | テンプレート | IAM capability
VPC | - | .github/workflows/cfm/vpc/vpc.yml | -
ECS | infrastructure | .github/workflows/cfm/ecs/ecs-infrastructure.yml | -
ECS | application | .github/workflows/cfm/ecs/ecs-application.yml | -
~~~

| 列 | 記載ルールと意味 |
| --- | --- |
| サービス | [services] に登録した名前。 |
| 接尾辞 | 1スタックなら -。複数なら infrastructure や application のような小文字の用途名を使う。生成名は eiei-mun-vpc、eiei-mun-ecs-infrastructure など。 |
| テンプレート | .github/workflows/cfm/ 配下の実在する .yml または .yaml。 |
| IAM capability | 不要なら -。IAM リソースを含むテンプレートで必要な場合は、現行実装が受け付ける CAPABILITY_NAMED_IAM。 |

本番の子は dev 環境で ra-men-role を使い、同時実行グループは cfn-<サービス名> を生成します。新サービスのスタック名と、その配下の AWS リソースを操作できる IAM 権限を確認してください。

## [parameters] CloudFormation に渡す値

本番の子が読みます。対象とパラメーター名の組み合わせは1行にします。パラメーターがなければ行は不要です。

~~~text
# サービス[/接尾辞] | パラメーター名 | 取得元 | 設定値 | 適用時期
ECS/infrastructure | VpcId | stack-output | VPC:VpcId | all
ECS/application | ClusterArn | stack-output | ECS/infrastructure:ClusterArn | all
ECS/application | DesiredCount | literal | 0 | create
LAMBDA | CodeVersion | env | LAMBDA_CODE_VERSION | all
~~~

| 列 | 記載ルールと意味 |
| --- | --- |
| 対象 | 1スタックならサービス名。接尾辞付きなら ECS/application の形式。 |
| パラメーター名 | テンプレートの Parameters にあるキーと同じ名前。大文字・小文字も合わせる。 |
| 取得元・設定値 | 下表の対応で記載する。 |
| 適用時期 | all は作成と更新で値を解決し、create は作成時だけ値を解決する。更新時に値を指定しない既存パラメーターは、テンプレートに残っていれば前回値を引き継ぐ。 |

| 取得元 | 設定値 | 意味 |
| --- | --- | --- |
| literal | 0 など | 固定値を渡す。 |
| env | LAMBDA_CODE_VERSION など | 子の実行時に設定済みの環境変数から読む。 |
| stack-output | VPC:VpcId、ECS/infrastructure:ClusterArn など | 参照先スタックの Outputs から値を読む。参照先は先に利用可能な状態にしておく。 |
| latest-ec2-image | {"owners":["amazon"],"filters":[{"Name":"state","Values":["available"]}]} 形式の JSON | 指定条件で EC2 AMI を検索し、作成日時が最新の AMI ID を渡す。実際のフィルタは OS やアーキテクチャまで絞る。 |

## 新しいサービスを追加する例

例として SQS キューを QUEUE サービスとして追加します。以下は実装例です。

1. .github/workflows/cfm/queue/queue.yml を作り、下のテンプレートを置く。
2. depend.txt の各セクションに下の例の行を追加する。テンプレートで IAM リソースを定義しないので capability は -。
3. ra-men-role に eiei-mun-queue の CloudFormation 操作と、テンプレートが使う SQS 操作の権限があることを確認する。
4. リポジトリルートから下のコマンドで、親の対象と本番の子のスタック計画を確認する。
5. PR でテンプレートと depend.txt を一緒にレビューする。main の親がダミーを指している間、マージ後は「QUEUE」の表示まで確認できる。

~~~yaml
Parameters:
  VisibilityTimeout:
    Type: Number
Resources:
  Queue:
    Type: AWS::SQS::Queue
    Properties:
      VisibilityTimeout: !Ref VisibilityTimeout
~~~

~~~text
[services]
QUEUE | .github/workflows/cfm/queue/** | -

[stacks]
QUEUE | - | .github/workflows/cfm/queue/queue.yml | -

[parameters]
QUEUE | VisibilityTimeout | literal | 30 | all
~~~

~~~bash
printf '%s\n' '.github/workflows/cfm/queue/queue.yml' > /tmp/queue-changed.txt
python3 .github/scripts/create-resource-plan.py \
  --manifest depend.txt --changed-files /tmp/queue-changed.txt --output /tmp/queue-plan.json
python3 .github/scripts/cloudformation-plan.py --manifest depend.txt --plan-service QUEUE
~~~

親の execution_order に QUEUE、本番子の計画に eiei-mun-queue が出れば、サービスとスタックの登録を確認できます。テンプレートとパラメーター名も確認し、スタックの実適用は本番の子を使う環境で行います。
