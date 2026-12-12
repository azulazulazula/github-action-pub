# Fixcontena

GitHub Actions の `Fixcontena` を `main` で手動実行する。既存 VPC の単一サブネットで検証し、結果を Actions サマリーに残す。

1. NGINX の HTTP アプリを Docker でビルドする。`/` はコミット SHA、`/healthz` は `ok` を返す。ランナー上で両方の応答を確認してから、専用のプライベート ECR `eiei-mun-fixcontena` にプッシュする。リポジトリがなければ初回起動で作成する。
2. NLB と ECS を作成し、前回成功したイメージの digest を Blue として起動する。成功履歴がない場合は、同じ Dockerfile からバージョン表示が `bootstrap` のイメージを作って使う。
3. 同じ ECS スタックに新しい digest の UPDATE チェンジセットを実行する。新しい ECS デプロイが `SUCCESSFUL`、本番 NLB の転送先が切り替わって healthy、起動済みタスクの digest が候補と一致することを確認する。同じ digest は変更なしとする。
4. 検証が終わったら、その実行で作成した ECS → NLB の順で削除する。成功したイメージにだけ `release-<run-id>-<attempt>` タグを付ける。ECR と既存 VPC は再利用する。既存の定期削除リストと区別するため、検証スタック名は `eiei-mun-fc-ecs-` または `eiei-mun-fc-nlb-` で始める。
5. ECR・ECS・NLB の処理と後片付けが成功したら「成功」、途中で失敗したら「❌ 失敗」と Actions 実行 URL を Slack の `#from-github` に送る。イメージ差分がない場合は「成功（変更なし）」とする。Fixdepoy と同じ Actions Secret `FIXDEPOY_FROM_GITHUB_WEBHOOK_URL` を使う。未設定や送信エラーの場合は、Actions サマリーに結果を残して通知ジョブを失敗させる。

## 実行前の準備

Green への切り替えと後片付けが成功すると、実際に稼働した ECS タスクの定義を `fixcontena-task-definitions` ブランチの `task-definitions/<実行ID>-<試行番号>.json` にプッシュする。コンテナの環境変数・シークレット参照・レジストリ認証情報は保存用 JSON から省く。GitHub への保存に失敗した場合は、Slack の結果にも実行 URL とともに表示する。

Slack 通知だけをテストする場合は、`Run workflow` で `main` を選び、`notification_test` をオンにする。ECR・ECS・NLB の操作は行わず、`#from-github` に「Fixcontena 通知テスト」と実行 URL を送る。Secret が未設定ならテストは失敗する。

- `ra-men-role` に、既存の Fixdepoy デプロイポリシーに加えて `.github/iam/policies/fixcontena.json` を別の管理ポリシーとして適用する。タスクは既存の `ecsTaskExecutionRole` で専用 ECR からイメージを取得する。
- NLB は内部向け。検証中の HTTP 接続には VPC に到達できる接続元が必要で、ECS / NLB のヘルスは AWS API で判定する。スタック削除後にその NLB の DNS へは接続できない。
- 過去イメージの整理を設定する場合は、少なくとも直近の成功タグと対応する digest を残す。
