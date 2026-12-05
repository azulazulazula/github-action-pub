import { appendFile, readFile } from "node:fs/promises";

const { GITHUB_EVENT_PATH, GITHUB_REPOSITORY, GITHUB_TOKEN, GITHUB_STEP_SUMMARY, FIXDEPOY_SLACK_WEBHOOK_URL } = process.env;
const { workflow_run: run } = JSON.parse(await readFile(GITHUB_EVENT_PATH, "utf8"));
const [owner, repo] = GITHUB_REPOSITORY.split("/");
const api = "https://api.github.com/repos/" + encodeURIComponent(owner) + "/" + encodeURIComponent(repo) + "/actions";

if (run?.name !== "Fixdepoy" || run.head_branch !== "main" || run.head_repository?.full_name !== GITHUB_REPOSITORY) {
  throw new Error("Unexpected Fixdepoy source workflow.");
}

async function github(path) {
  const response = await fetch(api + path, {
    headers: { Accept: "application/vnd.github+json", Authorization: "Bearer " + GITHUB_TOKEN },
    signal: AbortSignal.timeout(15000),
  });
  if (!response.ok) throw new Error("GitHub Actions API: " + response.status);
  return response;
}

async function jobLogs(job) {
  if (!job) return "";
  try {
    return await (await github("/jobs/" + job.id + "/logs")).text();
  } catch (error) {
    console.warn("ジョブ " + job.id + " のログを取得できませんでした。", error.message);
    return "";
  }
}

const attempt = "/runs/" + run.id + "/attempts/" + run.run_attempt;
const { jobs } = await (await github(attempt + "/jobs?per_page=100")).json();
const ecrStepName = "ECR スタックを作成して完了を待つ";
const ecrJob = jobs.find((job) => job.steps?.some((step) => step.name === ecrStepName));
const created = ecrJob?.steps.find((step) => step.name === ecrStepName)?.conclusion === "success";
const changeSetReady = jobs.some((job) => job.steps?.some(
  (step) => ["ECR のチェンジセットを作成", "依存順にチェンジセットを作成"].includes(step.name) &&
    step.conclusion === "success",
));
const failed = !["success", "skipped", "neutral"].includes(run.conclusion);
const failedStatuses = ["failure", "cancelled", "timed_out"];
const failedJob = jobs.find((job) => failedStatuses.includes(job.conclusion));
const failedStep = failedJob?.steps?.find((step) => failedStatuses.includes(step.conclusion));

const output = created ? await jobLogs(ecrJob) : "";
const uri = output.match(/^\S+\s+(\d{12}\.dkr\.ecr\.[a-z0-9-]+\.amazonaws\.com\/eiei-mun-ecr-\d{14})\s*$/m)?.[1];
const failureLogs = failed ? (created && failedJob?.id === ecrJob?.id ? output : await jobLogs(failedJob)) : "";
const denied = failureLogs.match(/is not authorized to perform:\s+([a-z][a-z0-9-]*:[A-Za-z0-9]+)/i)?.[1];
const verdict = failed ? "失敗・中断" : changeSetReady ? "チェンジセット作成成功" : created ? "ECR 作成成功" : run.conclusion === "success" ? "表示のみ" : "未実行";
const runUrl = "https://github.com/" + GITHUB_REPOSITORY + "/actions" + attempt;
const details = [
  "GitHub Actions: " + run.conclusion,
  created && ("ECR URI: " + (uri ?? "ログから取得できませんでした")),
  failedJob && ("停止箇所: " + (failedStep?.name ?? failedJob.name)),
  denied && ("権限不足: " + denied),
].filter(Boolean);

await appendFile(GITHUB_STEP_SUMMARY, [
  "## Fixdepoy 自動評価", "", "**" + verdict + "**", "",
  ...details.map((detail) => "- " + detail), "",
  "[元の実行ログ](" + runUrl + ")", "",
].join("\n"));

if (FIXDEPOY_SLACK_WEBHOOK_URL) {
  const statusLabels = {
    success: "成功",
    cancelled: "❌ キャンセル",
    timed_out: "❌ タイムアウト",
    skipped: "スキップ",
    neutral: "中立",
  };
  const status = statusLabels[run.conclusion] ?? "❌ 失敗";
  const prompt = [
    "AI への作業依頼",
    "1. この GitHub Actions の実行結果を評価してください。",
    "2. AWS 側の失敗なら、読み取り操作で原因を調査してください。",
    "3. 権限不足なら、対象ロール・必要なアクション・対象リソースを示して承認を求めてください。",
    "4. 承認後に必要な権限変更を適用し、前回のスタック状態を確認してください。重複作成のおそれがなければ再実行して、結果を確認してください。",
  ].join("\n");
  const response = await fetch(FIXDEPOY_SLACK_WEBHOOK_URL, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      text: "Fixdepoy " + status + "\n" + runUrl + "\n\n" + prompt,
      unfurl_links: false,
      unfurl_media: false,
    }),
    signal: AbortSignal.timeout(15000),
  });
  if (!response.ok || (await response.text()).trim() !== "ok") {
    throw new Error("Slack Webhook: " + response.status);
  }
} else {
  console.warn("#from-github の Webhook が未設定のため、Slack 通知をスキップしました。");
}
