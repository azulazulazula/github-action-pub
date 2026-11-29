# Git 開始時

- `git status --short --branch` → 現在のブランチと未コミットの変更を確認する。
- `git fetch origin` → GitHub の最新ブランチ情報を取得する。作業中のファイルは変更しない。
- `git switch --track origin/azula/test-2` → GitHub のブランチを追跡するローカルブランチ `azula/test-2` を作り、そこに切り替える。
- `git status --short --branch` → `azula/test-2` に切り替わったことを確認する。
- `git switch azula/test-2` → 作成済みのローカルブランチに切り替える。次回からはこちらでよい。
