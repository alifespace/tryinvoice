#!/usr/bin/env node
import { spawn } from 'node:child_process';
import { createInterface } from 'node:readline';
import { appendRunLog, detectTaskIds, eventCursor, resolvePrompt, waitForEmittedEvent } from './backend-common.mjs';

const argv = process.argv.slice(2);
const promptArg = argv.pop();
let model = '';
let effort = '';
let explicitStage = process.env.RALPH_STAGE || '';
let invalidArg = false;
for (let i = 0; i < argv.length; i += 1) {
  if (argv[i] === '--model' && argv[i + 1]) model = argv[++i];
  else if (argv[i] === '--effort' && argv[i + 1]) effort = argv[++i];
  else if (argv[i] === '--stage' && argv[i + 1]) explicitStage = argv[++i];
  else invalidArg = true;
}
if (
  invalidArg
  || !model
  || !promptArg
  || (effort && !['none', 'low', 'medium', 'high', 'xhigh', 'max'].includes(effort))
  || !['plan', 'builder', 'critic', 'finalizer'].includes(explicitStage)
) {
  console.error('用法：agy.mjs --model <模型> [--effort <none|low|medium|high|xhigh|max>] --stage <阶段> <Ralph 提示词>');
  process.exit(1);
}

let fullPrompt;
let cursor;
try {
  fullPrompt = await resolvePrompt(promptArg);
  cursor = await eventCursor();
} catch (error) {
  console.error(`无法读取 Ralph 任务或事件文件：${error.message}`);
  process.exit(1);
}

const stage = explicitStage;
const { task, subtask } = detectTaskIds(fullPrompt);
const agyArgs = [
  '--model', model,
  ...(effort ? ['--effort', effort] : []),
  '--dangerously-skip-permissions',
  '--disable-slash-commands',
  '--output-format', 'stream-json',
  '--print', fullPrompt,
];

const child = spawn(
  process.env.RALPH_AGY_BIN ?? 'agy',
  agyArgs,
  { stdio: ['ignore', 'pipe', 'inherit'], env: { ...process.env, PWD: process.cwd() } },
);
const startedAt = Date.now();

let failed = false;
let timedOut = false;
let tokens = null;
const idleTimeoutMs = Number(process.env.RALPH_AGY_IDLE_TIMEOUT_MS ?? 600_000);
let idleTimer = setTimeout(onIdleTimeout, idleTimeoutMs);
function resetIdleTimer() {
  clearTimeout(idleTimer);
  idleTimer = setTimeout(onIdleTimeout, idleTimeoutMs);
}
function onIdleTimeout() {
  timedOut = true;
  failed = true;
  console.error(`\nAGY 超过 ${Math.round(idleTimeoutMs / 1000)} 秒无输出，终止本次执行。`);
  child.kill('SIGTERM');
  setTimeout(() => child.kill('SIGKILL'), 5000).unref();
}

const output = createInterface({ input: child.stdout });
output.on('line', (line) => {
  resetIdleTimer();
  let event;
  try {
    event = JSON.parse(line);
  } catch {
    process.stdout.write(`${line}\n`);
    return;
  }
  if (event.event === 'step_update') {
    const step = event.step_update;
    if (step?.text_delta) process.stdout.write(step.text_delta);
    if (step?.step_type && !['user_input', 'agent_response'].includes(step.step_type) && step?.state === 'ACTIVE') {
      process.stdout.write(`\n[${step.step_type}]\n`);
    }
    if (step?.usage) tokens = step.usage;
  } else if (event.event === 'result') {
    if (event.result?.status && event.result.status !== 'SUCCESS') failed = true;
    if (event.result?.usage) tokens = event.result.usage;
  } else if (event.event === 'error') {
    failed = true;
    console.error('AGY 模型请求失败。');
  }
});

child.on('error', (error) => {
  clearTimeout(idleTimer);
  failed = true;
  console.error(`AGY CLI 启动失败：${error.message}`);
});

child.on('close', async (code, signal) => {
  clearTimeout(idleTimer);
  const event = await waitForEmittedEvent(cursor);
  if (!event) console.error('未检测到 Ralph 交接事件，本次执行判为失败。');
  const ok = Boolean(!failed && event && !code);
  await appendRunLog({
    runner: 'agy', stage, model, effort: effort || null, task, subtask,
    duration_ms: Date.now() - startedAt, tokens, exit_code: code ?? (signal ? 130 : 0),
    status: ok ? 'success' : 'failed', event,
    error_reason: ok ? null : (timedOut ? 'idle-timeout' : !event ? 'no-handoff' : `exit-${code ?? signal ?? 'unknown'}`),
  });
  process.stdout.write('\n');
  process.exitCode = code || (signal ? 130 : 0) || (!ok ? 1 : 0);
});

for (const signal of ['SIGINT', 'SIGTERM']) {
  process.on(signal, () => child.kill(signal));
}
