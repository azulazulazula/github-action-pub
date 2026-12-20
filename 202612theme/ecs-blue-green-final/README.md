# ECS ネイティブ Blue/Green の最終 CFn と試験結果

希望タスク数2台、サーキットブレーカーと自動ロールバック有効、ECS 標準の閾値、NLB の TCP 80 チェックを使った構成。各テンプレートは、環境ごとに異なる値をスタック名・パラメータ・AWS の擬似パラメータから取得する。

## 投入順と名前の差し替え

VPC と ECR を作成し、ECR に初回イメージを `:latest` で登録する。続いて NLB、ECS の順に作成する。

| テンプレート | 入力 | 差し替える値 |
| --- | --- | --- |
| [VPC](templates/vpc.yaml) | `VpcCidr`、`SubnetACidr`、`SubnetBCidr` | `検証用VPCのCIDR`、`検証用サブネット1のCIDR`、`検証用サブネット2のCIDR` |
| [ECR](templates/ecr.yaml) | `RepositoryName` | `検証用ECRリポジトリの名前` |
| [NLB](templates/nlb.yaml) | `VpcId`、`Subnets`、`VpcCidr` | `VPCスタックのVpcId出力`、`VPCスタックのSubnets出力`、`VPCスタックのVpcCidr出力` |
| [ECS](templates/ecs.yaml) | `VpcId`、`Subnets` | `VPCスタックのVpcId出力`、`VPCスタックのSubnets出力` |
| ECS | `NlbSecurityGroup`、`ProductionListenerArn`、`BlueArn`、`GreenArn` | `NLBスタックのSecurityGroupId出力`、`NLBスタックのListenerArn出力`、`NLBスタックのBlueArn出力`、`NLBスタックのGreenArn出力` |
| ECS | `RepositoryUri` | `ECRスタックのRepositoryUri出力` |
| ECS | `TaskExecutionRoleArn`、`LoadBalancerRoleArn` | `ECSタスク実行ロールのARN`、`ECSがNLBを操作するロールのARN` |
| ECS | `ImageUri` | 初回は空欄。その後は `対象ECRリポジトリURI@sha256:対象イメージのダイジェスト` |
| ECS | `CircuitBreakerMode` | `enabled` |

表の日本語の値は差し替え先の説明。デプロイ時は対象環境の有効な値を入力する。IAM は事前に用意したロールを入力する構成。

NLB スタックを更新する場合は、現在の本番転送先を調べて `ProductionTarget` に指定する。ECS の正常系完了を確認した後に 8080 版で異常系を実行する。

- [試験結果とログの抜粋](試験結果.md)
- [試験用 Dockerfile とビルド方法](../debug-docker/)