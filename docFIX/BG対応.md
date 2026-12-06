# ECS Blue/Green 対応

## ① やったこと

- 既存 VPC の単一サブネットに、内部 NLB、TCP 80/8080 のリスナー、IP ターゲットグループ 2 つ、Fargate サービスを構成した。ECS はネイティブの `BLUE_GREEN` を使う。
- 初回構築でテストリスナーを指定した際、`TEST_TRAFFIC_SHIFT` で ELB の無効トークン 403 が発生した。指定なしの #108、指定ありでの再試行 #109 はどちらも初回構築に成功した。403 の根本原因は未特定。
- 一時検証の後片付けを ECS → NLB の順に変更し、既存 VPC を保持した。ベイクを 5 分から 1 分、NLB の登録解除待ちを 300 秒から 120 秒に短縮した。
- Fixcontena で HTTP コンテナを Docker ビルドし、専用 ECR にプッシュした。初回の Blue を作成した後、同じ ECS スタックに Green の digest で UPDATE チェンジセットを実行した。
- 実機で本番 NLB の転送先変更、ECS の `SUCCESSFUL`、Green タスクの digest、ターゲットの HTTP ヘルス、自動削除、ECR の成功タグを確認した。実行は約 40 分。結果は Actions サマリーに記録した。

[指定ありの初回失敗](https://github.com/azulazulazula/github-action-pub/actions/runs/47516416163) · [#108 の比較実行](https://github.com/azulazulazula/github-action-pub/actions/runs/47522857372) · [#109 の再試行](https://github.com/azulazulazula/github-action-pub/actions/runs/47526672496) · [Fixcontena の Blue/Green 実行](https://github.com/azulazulazula/github-action-pub/actions/runs/47599603728)

## ② 最終的に何をすれば通るか

1. `main` に #110・#111・#112 を適用する。AWS の `ra-men-role` に Fixdepoy と Fixcontena の管理ポリシーを適用し、Fixcontena の NLB ターゲットグループに対する `ModifyTargetGroupAttributes` も許可する。Fargate の `ecsTaskExecutionRole` に ECR 取得権限を付ける。
2. GitHub Actions の **Fixcontena** を `main` で実行する。専用 ECR がなければ初回に作られる。初回は比較用イメージ、以後は最新の成功タグの digest が Blue になる。候補の digest が同じ場合は「変更なし」で終了する。
3. イメージが変わる回では、Blue と Green の ECS デプロイ ARN が異なり、Green が `SUCCESSFUL` の状態、本番リスナーが別ターゲットグループへ転送し、そのターゲットが healthy、稼働タスクの digest が候補と一致することをログで確認する。
4. ECS → NLB の両方が `DELETE_COMPLETE`、ECR に今回の `release-<run-id>-<attempt>` があり、Actions の `report` が成功していれば完了。VPC と ECR は次回用に保持する。
5. Slack にも通知する場合は `FIXCONTENA_SLACK_WEBHOOK_URL` を GitHub Actions Secret に登録する。成功・失敗・変更なしは Actions サマリーでも確認できる。

テストリスナー指定ありの初回作成だけを比較する場合は、**Fixdepoy ECS deployment** の手動入力で `test_listener` をオンにする。実際に旧版から新版へ切り替わるかを確認する場合は **Fixcontena** を使う。
