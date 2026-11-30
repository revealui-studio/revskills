#!/usr/bin/env node
// This trusted helper reads event payloads as data, never shell source.
import { readFileSync, writeFileSync } from 'node:fs';
const target = process.argv[2];
try {
  const event = JSON.parse(readFileSync(process.env.GITHUB_EVENT_PATH!, 'utf8'));
  const values: string[] = [];
  // A relayed pull request (workflow_run) carries no title or body; the trusted
  // workflow writes them to RELAY_PR_PATH from the API.
  const relayed =
    event.workflow_run && process.env.RELAY_PR_PATH
      ? JSON.parse(readFileSync(process.env.RELAY_PR_PATH, 'utf8'))
      : undefined;
  for (const item of [event.issue, event.pull_request, event.comment, relayed]) {
    if (!item || typeof item !== 'object') continue;
    for (const key of ['title', 'body']) if (typeof item[key] === 'string') values.push(item[key]);
  }
  writeFileSync(target, values.join('\n'), { flag: 'wx', mode: 0o600 });
} catch {
  console.error('Cannot prepare event scan input.');
  process.exitCode = 2;
}
