/**
 * Derive the assessment bank from the app's own verified questions.json and
 * write it as D1 SQL.
 *
 * See scripts/bank-sql.mjs for the projection and the validation rules; this
 * file is only the command-line wrapper around it.
 *
 * Usage:
 *   npm run seed                              # write seed/seed_bank.sql ONLY
 *   npm run seed -- --local                   # also apply it to the LOCAL D1
 *   npm run seed -- --remote --db newtons-playground-staging \
 *                              --config wrangler.staging.toml
 *                                            # also apply it to a NAMED remote
 *                                            # database, declared by a config
 *   npm run seed -- --version v2-official-150 # name the bank the file carries
 *
 * ## WHY THE LABEL IS CHECKED AGAINST THE TARGET
 *
 * The label decides which bank a row belongs to, and every read on the server
 * filters on it. A remote write whose label is not the one the target's own
 * configuration serves is REFUSED - see `bankVersionRefusal` below. The file
 * is still written (so it can be inspected), but nothing is applied.
 *
 * ## WHY THE TARGET HAS TO BE NAMED
 *
 * The old flags were `--apply` (which meant REMOTE) and `--local` (which meant
 * "write the file, and if you also pass --apply, use the local database"). Two
 * things were wrong with that.
 *
 * First, `--local` on its own did nothing to any database, while the usage
 * line said it ran against the local one - so the documented way to seed the
 * local database silently did not seed it.
 *
 * Second, a bare `--apply` reached the DEPLOYED database, and the database
 * name was hardcoded to `newtons_playground` - production - in every
 * invocation, so there was no way to aim the tool anywhere else.
 *
 * Now the target is always explicit and always resolved (scripts/target.mjs):
 *
 *   - no flags writes the file and touches NO database;
 *   - `--local` applies to the local D1 of the resolved configuration;
 *   - `--remote` needs `--db` and the configuration that declares it, and
 *     refuses without both;
 *   - a name that is not a binding in the configuration is refused, so the
 *     database id can never be guessed and the name can never fall back to a
 *     default.
 *
 * ## Why the pieces are exported
 *
 * `seedHeader` and `resolveTarget` are exported so the test suite can pin
 * them. The header once ended with a hardcoded "5 and 8 empty", which was true
 * of the placeholder bank and false of the approved one, and the flag rules
 * decided where production data was written. Both are exactly the kind of
 * thing that must be covered by a test rather than by a habit - so they are
 * pure functions, and they are tested.
 *
 * Importing this file does NOT run the seed: the work only happens when the
 * file is executed directly.
 */

import { writeFileSync, mkdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { execFileSync } from 'node:child_process';

import { buildBankSql, BankDiscrepancy, SESSION_QUESTION_COUNTS } from './bank-sql.mjs';
import {
  resolveTarget, describe, wranglerArgs, TargetError, readConfig,
  bankVersionFor as declaredBankVersion,
} from './target.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const OUTPUT = join(HERE, '..', 'seed', 'seed_bank.sql');
const ROOT = join(HERE, '..');

/**
 * The label the generated bank carries.
 *
 * ## WHY THIS DEFAULT IS NOT `v1-verified`
 *
 * The generator always builds the SAME content: the 150 approved questions in
 * `data/questions.json`. Only the LABEL is a choice. And the label used to
 * default to `v1-verified` - the label of the older, 60-question placeholder
 * bank - so `npm run seed` produced a file that said
 *
 *     -- version    v1-verified
 *     -- questions  150
 *
 * A file that describes itself wrongly is worse than no file. Applied to a
 * database that serves `v1-verified` - which is what production serves today -
 * those 150 rows land INSIDE the old bank's label, beside the old 60, and the
 * two banks are then indistinguishable to every read that filters on the
 * label. Applied to a database that serves `v2-official-150`, the rows land
 * where nobody is looking, and the seed "succeeded" while the server served
 * an empty bank.
 *
 * So the default is the label of the bank that is actually being built.
 */
export const DEFAULT_BANK_VERSION = 'v2-official-150';

/**
 * The label, from `--version` if it was given and the environment otherwise.
 *
 * `--version` exists because `BANK_VERSION=x npm run seed` is a POSIX
 * incantation that a Windows shell does not accept.
 */
export function selectedBankVersion(argv, env = process.env) {
  for (let i = 0; i < argv.length; i += 1) {
    if (argv[i] === '--version') {
      const value = argv[i + 1];
      if (!value || value.startsWith('--')) {
        throw new TargetError('--version needs a bank version label');
      }
      return value;
    }
  }
  return env.BANK_VERSION || DEFAULT_BANK_VERSION;
}

/**
 * May this bank be applied to this target?
 *
 * Returns "" when it may, or the reason it may not.
 *
 * The rule: a REMOTE database is served with the `BANK_VERSION` its own
 * configuration declares, and every read on that database filters on that
 * label. Seeding a file whose label differs writes rows the server will never
 * read - or, worse, rows that join a different bank's rows under the same
 * label. So a remote write whose label disagrees with the configuration's is
 * refused, and the operator is told both labels.
 *
 * A LOCAL database is exempt, and deliberately so: the local rehearsal runs
 * the Worker with `--var BANK_VERSION:...` on the command line, so the
 * configuration's own value is not the one the local server serves. The
 * difference is printed there instead of refused, because the local database
 * is a scratch one and the operator can see it.
 */
export function bankVersionRefusal(target, bankVersion) {
  if (!target || !target.write) return '';
  if (target.mode !== 'remote') return '';
  const config = readConfig(target.config);
  const declared = declaredBankVersion(config, target.env);
  if (declared === null) {
    return `the configuration ${target.config} declares no BANK_VERSION, so `
      + 'there is no label to match the seed against';
  }
  if (declared !== bankVersion) {
    return `the seed is labelled ${bankVersion} but ${target.config} serves `
      + `the bank ${declared}: applying it would put ${bankVersion} rows `
      + `inside the ${declared} bank, or in a bank nothing reads. Re-run with `
      + `BANK_VERSION=${declared} (or --version ${declared}) if that is `
      + 'really what is meant.';
  }
  return '';
}

/**
 * The header of the generated file.
 *
 * It must describe the bank that was actually built. The empty-session list
 * is derived from the expected counts, so it cannot contradict them.
 */
export function seedHeader(bankVersion, summary, rowCount, expected = SESSION_QUESTION_COUNTS) {
  const empty = Object.keys(expected)
    .map(Number)
    .filter((s) => Number(expected[s]) === 0)
    .sort((a, b) => a - b);
  return [
    `-- Newton's Playground - assessment bank seed.`,
    `-- GENERATED by cloudflare/scripts/seed-bank.mjs from data/questions.json.`,
    `-- Regenerate with \`npm run seed\`; do not hand-edit.`,
    ``,
    `-- version    ${bankVersion}`,
    `-- questions  ${rowCount}`,
    `-- sessions   ${summary.sessions.length} populated`
      + ` (${summary.sessions.join(', ')})`
      + (empty.length ? `, ${empty.join(' and ')} empty` : ''),
    ``,
  ].join('\n');
}

/**
 * Which database (if any) this invocation may write to.
 *
 * Delegates to scripts/target.mjs, which owns the rules. Kept here as the
 * name the test suite uses, and so the seed tool and the teacher tool cannot
 * drift apart in how they read a target.
 */
export function resolveTargetFor(argv) {
  return resolveTarget(argv, { cwd: ROOT });
}

function main() {
  const argv = process.argv.slice(2);
  let target;
  let bankVersion;
  try {
    target = resolveTargetFor(argv);
    bankVersion = selectedBankVersion(argv);
  } catch (error) {
    if (error instanceof TargetError) {
      console.error(error.message);
      process.exit(1);
    }
    throw error;
  }

  const { statements, summary, rows } = buildBankSql(bankVersion);
  const header = seedHeader(bankVersion, summary, rows.length);

  mkdirSync(dirname(OUTPUT), { recursive: true });
  writeFileSync(OUTPUT, `${header}${statements.join(';\n')};\n`, 'utf8');

  console.log(`seed - wrote ${OUTPUT}`);
  console.log(`seed - version=${bankVersion} sessions=[${summary.sessions}] questions=${rows.length}`);
  console.log('seed - data/questions.json was read and not written');

  if (!target.write) {
    console.log(`seed - no database was written (${target.reason || 'no target named'}).`);
    console.log('seed - to write one, name it: --local, or --remote --db <name> --config <file>');
    return;
  }

  // The label and the database have to agree before anything is written.
  const refusal = bankVersionRefusal(target, bankVersion);
  if (refusal) {
    console.error(`seed - REFUSING TO WRITE: ${refusal}`);
    console.error(`seed - the file ${OUTPUT} was written, but nothing was applied.`);
    process.exit(1);
  }
  if (target.mode !== 'remote') {
    const declared = declaredBankVersion(readConfig(target.config), target.env);
    if (declared !== null && declared !== bankVersion) {
      console.log(`seed - note: the local database is served with `
        + `BANK_VERSION=${declared} by the rehearsal, while this file is `
        + `labelled ${bankVersion}.`);
    }
  }

  console.log(`seed - applying to ${describe(target)}`);
  // Spawn the wrangler CLI through `node` rather than `npx.cmd`: on Windows,
  // execFileSync cannot spawn a .bat/.cmd shim without a shell (EINVAL since
  // the CVE-2024-27980 fix), and a shell would re-expose quoting.
  const wranglerBin = join(
    ROOT, 'node_modules', 'wrangler', 'bin', 'wrangler.js');
  execFileSync(
    process.execPath,
    [wranglerBin, ...wranglerArgs(target, { file: OUTPUT })],
    { stdio: 'inherit', cwd: ROOT },
  );
}

// Only run when this file is executed directly. Importing it must never write
// a file or touch a database.
const invokedDirectly = process.argv[1]
  && pathToFileURL(process.argv[1]).href === import.meta.url;

if (invokedDirectly) {
  try {
    main();
  } catch (error) {
    if (error instanceof BankDiscrepancy) {
      console.error(`seed - BANK DISCREPANCY: ${error.message}`);
      process.exit(1);
    }
    console.error(String(error?.message ?? error));
    process.exit(1);
  }
}
