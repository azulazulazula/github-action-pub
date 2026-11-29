# 旧環境のワークフロー資料

当時のデプロイ構成を参照するために保存しています。

- [backend.yml](backend.yml) はバックエンドのテストとビルドを行い、main への対象変更の反映時に SSH で旧サーバーへデプロイしていました。
- [frontend.yml](frontend.yml) は main への対象変更の反映時に、フロントエンドを旧環境の S3 バケットへ同期していました。
- [parent.yaml](parent.yaml) は PR の承認時に子ワークフローを起動していた旧親です。現在は [parent2.yaml](../../.github/workflows/parent2.yaml) が main へのマージ後に子を起動します。
- [provision-ecs-infrastructure.yml](provision-ecs-infrastructure.yml) は旧 ECS 専用ワークフローです。ECS の構築は [childresource.yaml](../../.github/workflows/childresource.yaml) が直接実行します。

- [deploy-ecs-application.yml](deploy-ecs-application.yml) は、CodeBuild でイメージをビルド・push し、ECS アプリを手動デプロイしていた旧方式です。
- [deploy-ecs-hello-world.yml](deploy-ecs-hello-world.yml) は、GitHub Actions でイメージをビルドし、比較用の ECS スタックを手動デプロイしていた旧方式です。
