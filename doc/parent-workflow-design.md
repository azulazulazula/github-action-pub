# PR から後続ワークフローまでの処理

対象は main のコミット 33822b4。サービスの追加方法は [depend.txt の使い方](depend-txt-guide.md) を参照してください。

## PR の承認とマージ

現行の親ワークフローが後続処理を許可する条件は、main 宛ての対象 PR がマージ済みであることです。PR の承認をマージの必須条件にするには、GitHub 側で main のブランチ保護またはルールセットを設定します。2026年11月30日の確認では、main のブランチ保護は無効で、適用中のルールセットはありませんでした。

## 親ワークフローの起動条件

5〜11行目の branches・types・paths により、main 宛ての PR が閉じられ、指定パスに変更があるときに起動します。20行目の merged 条件により、マージ済みの PR だけが後続ジョブに進みます。[起動条件とジョブ条件](https://github.com/azulazulazula/github-action-pub/blob/33822b4/.github/workflows/parent2.yaml#L4-L20)

~~~yaml
on:
  pull_request:
    branches: [main]
    types: [closed]
    paths:
      - '.github/workflows/cfm/**'
      - 'src/**'

jobs:
  dispatch-in-order:
    if: github.event.pull_request.merged == true
~~~

対象パスに変更があっても、マージせずに閉じた PR ではジョブがスキップされます。PR の作成やレビュー承認だけでは後続ジョブは実行されません。

## マージ後の処理

| 行 | コードと処理 |
| --- | --- |
| [24〜27行目](https://github.com/azulazulazula/github-action-pub/blob/33822b4/.github/workflows/parent2.yaml#L24-L27) | checkout の ref に pull_request.merge_commit_sha を指定し、反映済みのコミットを取得する。 |
| [29〜40行目](https://github.com/azulazulazula/github-action-pub/blob/33822b4/.github/workflows/parent2.yaml#L29-L40) | PR の変更ファイルを取得し、create-resource-plan.py に depend.txt と変更パスを渡す。直接変更されたサービスの中で依存順を計算する。 |
| [45〜46行目](https://github.com/azulazulazula/github-action-pub/blob/33822b4/.github/workflows/parent2.yaml#L45-L46)・[63〜67行目](https://github.com/azulazulazula/github-action-pub/blob/33822b4/.github/workflows/parent2.yaml#L63-L67) | gh workflow run で子を1サービスずつ起動する。対象ブランチは PR のベースである main。サービス名、リクエスト ID、phase=deploy、マージ済み SHA を渡す。 |
| [69〜90行目](https://github.com/azulazulazula/github-action-pub/blob/33822b4/.github/workflows/parent2.yaml#L69-L90) | リクエスト ID を含む実行名で子を特定し、gh run watch --exit-status で待つ。子の実行 URL と成否を1行で出力し、成功時は次の子、失敗時は親ジョブを終了コード1で止める。 |

現在は [53行目](https://github.com/azulazulazula/github-action-pub/blob/33822b4/.github/workflows/parent2.yaml#L53) が childresource_dummy.yaml を指定しているため、子はサービス名を表示します。共通の本番子は childresource.yaml で、サービスに対応するスタックを CloudFormation で順次適用します。
