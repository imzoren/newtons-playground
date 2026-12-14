/**
 * Create the first teacher account on a D1 database.
 *
 * Ported in spirit from `backend/tools.py create_teacher`, which is the
 * SUPPORTED way to create the first teacher on a deployment where registration is
 * closed. That matters: `POST /v1/teacher/register` is off by default, and the
 * reason it is off is that a public HTTPS endpoint where anyone can mint a
 * teacher account is a deployment where anyone can read every class's results.
 *
 * So the first account is bootstrapped out of band, by someone who already has
 * database access - which is a strictly smaller set of people than "anyone who
 * can reach the URL".
 *
 * ## WHAT THIS DOES NOT DO
 *
 * It does not enable registration, and it does not print the password, the hash,
 * or any token. It writes the INSERT to a temporary file, hands that file to
 * `wrangler d1 execute`, and deletes the file - so the password hash never
 * appears in a command line, where it would be visible in the process list and
 * in any shell history.
 *
 * ## THE TARGET MUST BE NAMED
 *
 * This script used to default to `--remote` and to the hardcoded production
 * database `newtons_playground`. A staging operator who ran it without a flag
 * would have created a teacher in PRODUCTION - silently, and with a real
 * password hash.
 *
 * So there is no default any more:
 *
 *   - no target at all means NO database write, and the usage is printed;
 *   - `--local` writes to the local D1 of the resolved configuration;
 *   - `--remote` must also name the database (`--db`) and the configuration
 *     that declares it (`--config` / `--env`), and a name that is not a
 *     binding in that configuration is refused.
 *
 * The resolved target is printed, with its classification - local, staging or
 * production - before anything is written.
 *
 * Usage:
 *   node scripts/create-teacher.mjs --email a@b.c --name "Ana Reyes" --local
 *   node scripts/create-teacher.mjs --email a@b.c --name "Ana" --password "..." \
 *        --remote --db newtons-playground-staging --config wrangler.staging.toml
 *
 * With no --password, the password is read from the terminal without echo.
 */

import { writeFileSync, unlinkSync, existsSync, mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { execFileSync } from 'node:child_process';
import readline from 'node:readline';

import { hashSecret } from '../src/identity.js';
import { resolveTarget, describe, wranglerArgs, TargetError } from './target.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const ROOT = join(HERE, '..');
const MIN_PASSWORD = 12;
const MAX_PASSWORD = 128;

export function parseArgs(argv) {
  // There is NO default target. `remote: true` used to live here, which meant
  // that a command with no flag wrote to the deployed database.
  const args = { local: false, remote: false, passwordStdin: false };
  for (let i = 0; i < argv.length; i += 1) {
    const value = argv[i];
    if (value === '--email') args.email = argv[++i];
    else if (value === '--username') args.username = argv[++i];
    else if (value === '--name') args.name = argv[++i];
    else if (value === '--password') args.password = argv[++i];
    else if (value === '--password-stdin') args.passwordStdin = true;
    else if (value === '--iterations') args.iterations = Number(argv[++i]);
    else if (value === '--db') args.db = argv[++i];
    else if (value === '--config') args.config = argv[++i];
    else if (value === '--env') args.env = argv[++i];
    else if (value === '--local') { args.local = true; args.remote = false; }
    else if (value === '--remote') { args.local = false; args.remote = true; }
    else if (value === '--help' || value === '-h') args.help = true;
    else throw new Error(`unknown argument: ${value}`);
  }
  return args;
}

function usage() {
  console.log(`
create-teacher - bootstrap the first teacher account on a D1 database.

  --email ADDRESS      required
  --username USERNAME  optional; unique login name (e.g. admin). Requires the
                       teacher_usernames migration to be applied first.
  --name DISPLAY_NAME  required
  --password SECRET    optional; prompted for without echo when absent
  --password-stdin     optional; read the password from stdin, one line.
                       Nothing is echoed, and the secret never appears in a
                       command line, in the process list, or in a log. This
                       is the route to use where there is no terminal: a CI
                       job, a deployment script, or an operator who would
                       rather pipe a secret than type it.
  --iterations N       PBKDF2 iterations; must match the deployment's default
                       (${process.env.PBKDF2_ITERATIONS || '10000'}) or the account
                       will still verify - the count is stored in the hash - but
                       a mismatch in cost is confusing to read later

  THE TARGET MUST BE NAMED. There is no default, because the old default was
  the deployed database, and a staging operator who forgot a flag would have
  created a teacher in production.

  --local                          write to the LOCAL D1 of the configuration
  --remote --db NAME               write to the NAMED deployed database
  --config PATH                    the wrangler configuration that declares it
  --env NAME                       its [env.NAME] section, if that is where the
                                    binding lives

  Examples:
    --local
    --remote --db newtons-playground-staging --config wrangler.staging.toml
`);
}

/**
 * Read a secret without echo.
 *
 * `readline` with no output stream set stops echoing on a TTY. On Windows a
 * non-TTY stdin cannot be hidden by this route, so the caller is told to pass
 * --password rather than being silently shown what they type.
 */
function promptSecret(prompt) {
  if (!process.stdin.isTTY) {
    console.error('stdin is not a terminal, so a typed password would be echoed.');
    console.error('Pass --password instead.');
    process.exit(2);
  }
  const rl = readline.createInterface({ input: process.stdin, output: process.stdout, terminal: true });
  return new Promise((resolve) => {
    const originalWrite = rl._writeToOutput?.bind(rl);
    rl._writeToOutput = (chunk) => {
      if (chunk.includes(prompt)) originalWrite?.(chunk);
    };
    rl.question(prompt, (answer) => {
      rl.output.write('\n');
      rl.output.write = originalWrite ? originalWrite.bind(rl.output) : rl.output.write;
      rl.close();
      resolve(answer);
    });
  });
}

/**
 * Read a secret from stdin, one line, with nothing echoed anywhere.
 *
 * WHY THIS EXISTS
 * ===============
 *
 * The password has three safe homes and no unsafe ones:
 *
 *   1. typed at a terminal, without echo (`promptSecret`);
 *   2. piped in on stdin, read here - for a session with no terminal, which
 *      is a CI job, a deployment script, or an agent with no TTY;
 *   3. passed as `--password`, which is the tool's own last resort.
 *
 * The third is genuinely the worst of the three: a command line is visible in
 * the process list, in the shell history and in any log that records the
 * command, and this script's whole reason for writing the INSERT to a
 * temporary file is that the password HASH must not appear there. A password
 * that is worse than its hash has no place on a command line.
 *
 * So the stdin route is not a convenience: it is the route that keeps the
 * secret out of every place a command line goes.
 *
 * The read is a single line, it is not echoed, and it is not stored: the
 * caller is expected to have written it somewhere the operator controls, and
 * to have removed it afterwards.
 */
export async function readSecretFromStdin(stream = process.stdin) {
  const chunks = [];
  for await (const chunk of stream) {
    chunks.push(chunk);
  }
  const text = Buffer.concat(chunks.map((c) => Buffer.from(c))).toString('utf8');
  // The first line only: a trailing newline is the end of the secret, and
  // anything after it is not part of it.
  const line = text.split(/\r?\n/, 1)[0];
  return line.replace(/\r$/, '');
}

function literal(value) {
  return `'${String(value).replace(/'/g, "''")}'`;
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  if (args.help) { usage(); return; }
  if (!args.email || !args.email.includes('@')) {
    console.error('create-teacher - --email is required and must look like an address');
    process.exit(2);
  }
  if (!args.name || args.name.trim() === '') {
    console.error('create-teacher - --name is required');
    process.exit(2);
  }

  // The target is resolved BEFORE the password is asked for, so an operator
  // who has not named a database is not prompted for a secret first and then
  // told the command was refused.
  let target;
  try {
    target = resolveTarget(
      [
        ...(args.local ? ['--local'] : []),
        ...(args.remote ? ['--remote'] : []),
        ...(args.db ? ['--db', args.db] : []),
        ...(args.config ? ['--config', args.config] : []),
        ...(args.env ? ['--env', args.env] : []),
      ],
      { cwd: ROOT },
    );
  } catch (error) {
    if (error instanceof TargetError) {
      console.error(`create-teacher - ${error.message}`);
      process.exit(1);
    }
    throw error;
  }
  if (!target.write) {
    console.error('create-teacher - NO database was named, so NO teacher was '
      + 'created.');
    console.error('create-teacher - name the target explicitly:');
    console.error('create-teacher -   --local');
    console.error('create-teacher -   --remote --db <name> --config <file>');
    usage();
    process.exit(2);
  }
  console.log(`create-teacher - target: ${describe(target)}`);

  const password = args.password
    ?? (args.passwordStdin ? await readSecretFromStdin()
      : await promptSecret('password: '));
  if (typeof password !== 'string' || password.length < MIN_PASSWORD) {
    console.error(`create-teacher - a password must be at least ${MIN_PASSWORD} characters`);
    process.exit(2);
  }
  if (password.length > MAX_PASSWORD) {
    console.error(`create-teacher - a password must be at most ${MAX_PASSWORD} characters`);
    process.exit(2);
  }

  const iterations = Number.isInteger(args.iterations) && args.iterations > 0
    ? args.iterations
    : Number(process.env.PBKDF2_ITERATIONS || 10000);

  const email = args.email.trim().toLowerCase().slice(0, 254);
  const name = args.name.trim().slice(0, 120);
  const username = args.username ? args.username.trim().toLowerCase() : null;
  if (args.username && !/^[a-z0-9][a-z0-9._-]{2,29}$/.test(username)) {
    console.error('create-teacher - --username must be 3-30 characters: letters, '
      + 'digits, dot, underscore or hyphen, starting with a letter or digit');
    process.exit(2);
  }
  const hash = await hashSecret(password, iterations);
  const now = new Date().toISOString();

  // The INSERT is written to a private temporary file rather than passed on a
  // command line, so the password hash never appears in the process list.
  const dir = mkdtempSync(join(tmpdir(), 'np-create-teacher-'));
  const file = join(dir, 'insert.sql');
  const insertSql = username
    ? `INSERT INTO teachers (email, username, display_name, password_hash, created_at)\n`
      + `VALUES (lower(${literal(email)}), ${literal(username)}, ${literal(name)}, ${literal(hash)}, ${literal(now)});\n`
    : `INSERT INTO teachers (email, display_name, password_hash, created_at)\n`
      + `VALUES (lower(${literal(email)}), ${literal(name)}, ${literal(hash)}, ${literal(now)});\n`;
  writeFileSync(file, insertSql, { encoding: 'utf8', mode: 0o600 });

  try {
    // See scripts/seed-bank.mjs: on Windows, spawning the `npx.cmd` shim via
    // execFileSync needs a shell (EINVAL), so the wrangler CLI is started with
    // `node` directly instead - no shell, no re-quoting of the secret-bearing file path.
    const wranglerBin = join(ROOT, 'node_modules', 'wrangler', 'bin', 'wrangler.js');
    execFileSync(
      process.execPath,
      [wranglerBin, ...wranglerArgs(target, { file })],
      { stdio: 'inherit', cwd: ROOT },
    );
  } finally {
    if (existsSync(file)) unlinkSync(file);
  }

  console.log('');
  console.log(`create-teacher - ${email} created in ${describe(target)}`);
  if (username) console.log(`create-teacher - username: ${username}`);
  console.log(`create-teacher - PBKDF2 iterations recorded in the hash: ${iterations}`);
  console.log(`create-teacher - sign in at / with ${username || 'that address'} and password`);
  console.log('create-teacher - registration stays closed; this changed nothing else');
}

// Only run when this file is executed directly. Importing it must never
// create a teacher: a test suite imports this file to pin the argument rules
// and the secret handling, and a module that acts on import would create a
// teacher as a side effect of reading it.
const invokedDirectly = process.argv[1]
  && pathToFileURL(process.argv[1]).href === import.meta.url;

if (invokedDirectly) {
  main().catch((error) => {
    console.error(`create-teacher - ${error.message}`);
    process.exit(1);
  });
}