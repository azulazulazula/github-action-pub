# ECS ヘルスチェック用のデバッグコンテナ

同じ Dockerfile をビルド引数 `MESSAGE` で切り替える。Dockerfile と起動スクリプトがあるこのディレクトリで実行する。

| パターン | MESSAGE | TCP 80 | HTTP 80 | HTTP 8080 |
| --- | --- | --- | --- | --- |
| 正常 | Hello | 成功 | 200、本文 Hello | 接続不可 |
| HTTP 異常 | NoHttp | 成功 | HTTP 応答なし | 接続不可 |
| TCP ポート不一致 | 8080 | 接続不可 | 接続不可 | 200、本文 8080 |

```sh
docker build --build-arg MESSAGE=Hello -t ecs-debug-hello .
docker build --build-arg MESSAGE=NoHttp -t ecs-debug-nohttp .
docker build --build-arg MESSAGE=8080 -t ecs-debug-8080 .

docker run -d --name ecs-debug-hello -p 127.0.0.1:18080:80 ecs-debug-hello
docker run -d --name ecs-debug-nohttp -p 127.0.0.1:18081:80 ecs-debug-nohttp
docker run -d --name ecs-debug-8080 -p 127.0.0.1:18082:8080 ecs-debug-8080

docker logs ecs-debug-hello
docker logs ecs-debug-nohttp
docker logs ecs-debug-8080
```

起動時とその後60秒おきに、メッセージとコンテナ内からの TCP／HTTP 疎通結果を標準出力に記録する。結果は `docker logs` で確認する。8080 パターンで ECS または NLB のチェック先を80にすると、ポート不一致の試験になる。

```sh
docker rm -f ecs-debug-hello ecs-debug-nohttp ecs-debug-8080
```