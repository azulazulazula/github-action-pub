# Fixcontena の HTTP 画面を SSM 経由で撮影する

## 構成

| 用途 | CFN と設定 |
| --- | --- |
| SSM 専用ロールとインスタンスプロファイル | `FixcontenaSsmRole.yaml`。EC2 が引き受けるロールに `AmazonSSMManagedInstanceCore` を付ける。 |
| 撮影用の一時ノード | `FixcontenaSsmNode.yaml`。ムンバイの既存 VPC と NLB と同じサブネットで、Amazon Linux 2023 ARM の `t4g.nano` を起動する。 |
| 到達経路 | サブネットの既存 IGW ルートと一時パブリック IPv4 を使用する。セキュリティグループは受信ルールなし、送信は SSM 用 HTTPS と VPC 内 NLB 用 HTTP。 |
| 後片付け | 撮影後にノードのスタックを削除する。EC2 とルート EBS を削除し、一時パブリック IPv4 を解放する。 |

CFN は `.github/workflows/cfm/ssm/` に置く。ノード用 CFN はロールスタックが公開するインスタンスプロファイルを参照する。既存の Fixdepoy が監視する `cfnFIX/` の外にあるので、マージしてもノードは起動しない。

## ノードを用意する

ロールスタック `eiei-mun-fixcontena-ssm-role` を作成済みであることを確認する。ノードの作成は撮影時に行う。

```powershell
aws cloudformation deploy --region ap-south-1 --stack-name eiei-mun-fixcontena-ssm-node --template-file .github/workflows/cfm/ssm/FixcontenaSsmNode.yaml
aws cloudformation describe-stacks --region ap-south-1 --stack-name eiei-mun-fixcontena-ssm-node --query "Stacks[0].Outputs[?OutputKey=='InstanceId'].OutputValue" --output text
aws ssm describe-instance-information --region ap-south-1 --query 'InstanceInformationList[].[InstanceId,PingStatus]' --output table
```

対象ノードが `Online` になってから接続する。接続する端末に AWS CLI と Session Manager プラグインを用意し、操作する IAM プリンシパルに対象インスタンスと `AWS-StartPortForwardingSessionToRemoteHost` に対する `ssm:StartSession` を許可する。ポート転送を許可する操作ユーザーは用途に合わせて管理する。

## Blue と Green の画面を残す

1. Fixcontena を実行し、その実行で作成した内部 NLB の DNS 名を取得する。NLB のどの実行を確認したか分かるように、Actions の実行 URL と NLB の DNS 名を記録する。
2. 下記の JSON を `ssm-port-forward.json` として保存し、２つのプレースホルダーを置き換える。Session Manager を起動した端末でセッションを開いておく。

```json
{
  "Target": "i-INSTANCE_ID",
  "DocumentName": "AWS-StartPortForwardingSessionToRemoteHost",
  "Parameters": {
    "host": ["INTERNAL_NLB_DNS"],
    "portNumber": ["80"],
    "localPortNumber": ["8080"]
  }
}
```

```powershell
aws ssm start-session --region ap-south-1 --cli-input-json file://ssm-port-forward.json
```

3. ブラウザで `http://127.0.0.1:8080/` を開き、Blue の本文をアドレスバー付きで撮影する。同じ URL をキャッシュを使わず再読み込みし、Green の本文に変わったら同じように撮影する。ブラウザの URL はローカル転送先なので、転送先の NLB 名は手順１の記録と照合する。
4. 画像を `blue.png` と `green.png` として保存し、Actions の実行 URL と一緒に保管する。現行の Fixcontena は切り替え確認後に NLB を自動削除するため、２枚目も削除前に撮る。撮影時間を確保するために削除を制御する機能を使う場合は、ワークフローの追加変更が必要。
5. SSM セッションを終了し、撮影ノードのスタックを削除する。

```powershell
aws cloudformation delete-stack --region ap-south-1 --stack-name eiei-mun-fixcontena-ssm-node
aws cloudformation wait stack-delete-complete --region ap-south-1 --stack-name eiei-mun-fixcontena-ssm-node
```

参考 [AWS の Session Manager リモートホストへのポート転送](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-sessions-start.html#sessions-remote-port-forwarding)
