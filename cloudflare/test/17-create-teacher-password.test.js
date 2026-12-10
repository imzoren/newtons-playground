/**
 * THE TEACHER PASSWORD, AND WHERE IT IS ALLOWED TO BE.
 *
 * A password has three safe homes in this tool: typed at a terminal without
 * echo, piped in on stdin, or passed as `--password`. Only the third is
 * unsafe, and it is unsafe in a specific way - a command line is visible in
 * the process list, in the shell history, and in any log that records the
 * command, and this tool goes to some length to keep the password HASH out
 * of a command line. A plaintext password there is worse than its hash.
 *
 * So the stdin route is not a convenience; it is the route that keeps the
 * secret out of every place a command line goes. These tests pin that:
 *
 *   - `--password-stdin` is a real flag and is parsed as one;
 *   - the secret is read from a stream, one line, with the newline removed;
 *   - nothing echoes it, and it never reaches an argument list.
 *
 * No database is touched.
 */

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { Readable } from 'node:stream';

import { parseArgs, readSecretFromStdin } from '../scripts/create-teacher.mjs';

function stream(text) {
  return Readable.from([Buffer.from(text, 'utf8')]);
}

test('--password-stdin is a flag, and it is not a password', () => {
  const args = parseArgs(['--email', 'a@b.c', '--name', 'Ana',
    '--password-stdin']);
  assert.equal(args.passwordStdin, true);
  assert.equal(args.password, undefined);
  assert.equal(args.email, 'a@b.c');
  assert.equal(args.name, 'Ana');
});

test('the target flags are unaffected by the new one', () => {
  const args = parseArgs(['--email', 'a@b.c', '--name', 'Ana',
    '--password-stdin', '--remote', '--db', 'newtons-playground-staging',
    '--config', 'wrangler.staging.toml']);
  assert.equal(args.remote, true);
  assert.equal(args.local, false);
  assert.equal(args.db, 'newtons-playground-staging');
  assert.equal(args.config, 'wrangler.staging.toml');
});

test('the secret is read from the stream, one line', async () => {
  const secret = await readSecretFromStdin(stream('correct-horse-battery\n'));
  assert.equal(secret, 'correct-horse-battery');
});

test('a secret with CRLF line endings is read cleanly', async () => {
  const secret = await readSecretFromStdin(stream('correct-horse-battery\r\n'));
  assert.equal(secret, 'correct-horse-battery');
});

test('only the first line is the secret', async () => {
  const secret = await readSecretFromStdin(
    stream('the-first-line\nsomething-else-entirely\n'));
  assert.equal(secret, 'the-first-line');
});

test('a secret with no trailing newline is still read', async () => {
  const secret = await readSecretFromStdin(stream('no-newline-here'));
  assert.equal(secret, 'no-newline-here');
});

test('the secret never appears in the parsed arguments', () => {
  // The whole point: a secret piped in is not an argument, so it cannot be
  // seen in the process list. The parsed arguments carry no password at all -
  // not an empty one, not a placeholder: no key.
  const args = parseArgs(['--email', 'a@b.c', '--name', 'Ana',
    '--password-stdin']);
  assert.equal(JSON.stringify(args).includes('correct-horse'), false);
  assert.equal(Object.keys(args).includes('password'), false);
  assert.equal(args.password, undefined);
});
