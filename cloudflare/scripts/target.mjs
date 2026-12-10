/**
 * Which database does a write go to, and may it go there at all?
 *
 * ## WHY THIS EXISTS
 *
 * Two scripts in this repository write to D1: `seed-bank.mjs` and
 * `create-teacher.mjs`. Both used to hardcode the database name
 * `newtons_playground`, and the teacher script defaulted to `--remote`. So a
 * staging operator who ran either of them without a flag wrote to
 * **production** - and a staging operator who ran the teacher script with
 * `--local` would still have written to production, because the default
 * overrode the intent.
 *
 * A write that lands in the wrong database is not a mistake that announces
 * itself. The seed would look like it worked. The teacher would exist, in the
 * wrong place, with a real password hash in it.
 *
 * So the target is now:
 *
 *   - always EXPLICIT: no flags means no database write at all;
 *   - always RESOLVED: the database name must exist as a binding in the
 *     configuration being used, with its id, so the id can never be guessed
 *     and the name can never fall back to a default;
 *   - always CLASSIFIED: local, staging or production, so the operator sees
 *     which one they are about to write to, in the tool's own words, before
 *     the write happens;
 *   - and CONFLICTING flags are refused rather than reconciled.
 *
 * Nothing here reads a credential, writes a database, or creates a resource.
 * It resolves a target and refuses the ones that are not safe.
 */

import { existsSync, readFileSync } from 'node:fs';
import { dirname, isAbsolute, join, resolve } from 'node:path';

export const MODE_LOCAL = 'local';
export const MODE_REMOTE = 'remote';

export class TargetError extends Error {}

/**
 * Read the parts of a wrangler configuration this module needs: the worker
 * name, the D1 bindings, and the `[env.NAME]` sections.
 *
 * A full TOML parser is not needed and is not wanted: the shape read here is
 * `name = "..."` plus `[[d1_databases]]` blocks, and a parser that quietly
 * mis-reads a more exotic file would be worse than one that refuses it.
 */
export function readConfig(path) {
  if (!existsSync(path)) {
    throw new TargetError(`no wrangler configuration at ${path}`);
  }
  const text = readFileSync(path, 'utf8');
  const config = { path, name: null, d1: [], envs: {}, vars: {} };

  let section = null;
  let envName = null;
  let current = null;

  for (const raw of text.split('\n')) {
    const line = raw.trim();
    if (line === '' || line.startsWith('#')) continue;
    if (line.startsWith('[') && line.endsWith(']')) {
      // `[[d1_databases]]` is an array-of-tables header: slicing the outer
      // brackets leaves one pair, so they are stripped here too.
      const header = line.slice(1, -1).trim().replace(/^\[|\]$/g, '');
      if (header === 'd1_databases') {
        section = 'd1';
        current = { binding: null, database_name: null, database_id: null };
        config.d1.push(current);
        continue;
      }
      if (header === 'vars') {
        section = 'vars';
        current = null;
        continue;
      }
      if (header.startsWith('env.')) {
        section = 'env';
        envName = header.slice(4).trim();
        config.envs[envName] = { name: null, d1: [], vars: {} };
        current = null;
        continue;
      }
      section = null;
      current = null;
      continue;
    }
    const match = line.match(/^([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$/);
    if (!match) continue;
    const key = match[1];
    const rawValue = match[2].trim();
    const value = rawValue.replace(/^"(.*)"$/, '$1');
    if (section === 'd1' && current) {
      if (key === 'binding') current.binding = value;
      else if (key === 'database_name') current.database_name = value;
      else if (key === 'database_id') current.database_id = value;
      continue;
    }
    if (section === 'vars') {
      // The variables a Worker is SERVED with. `BANK_VERSION` is the one that
      // matters here: it is the label every scoring read filters on.
      config.vars[key] = value;
      continue;
    }
    if (section === 'env' && envName) {
      const env = config.envs[envName];
      if (key === 'name') env.name = value;
      continue;
    }
    if (section === null && key === 'name' && config.name === null) {
      config.name = value;
    }
  }
  return config;
}

/** The variables visible for a chosen environment: the top level, or the env's. */
export function varsFor(config, envName) {
  if (!envName) return config.vars;
  const env = config.envs[envName];
  if (!env) {
    throw new TargetError(
      `the configuration has no [env.${envName}] section (${config.path})`);
  }
  return Object.keys(env.vars).length ? env.vars : config.vars;
}

/** The bank version a configuration serves, or null when it declares none. */
export function bankVersionFor(config, envName) {
  const vars = varsFor(config, envName);
  const value = vars.BANK_VERSION;
  return value === undefined || value === null ? null : String(value);
}

/** The bindings visible for a chosen environment: the top level, or `[env.NAME]`. */
export function bindingsFor(config, envName) {
  if (!envName) return config.d1;
  const env = config.envs[envName];
  if (!env) {
    throw new TargetError(
      `the configuration has no [env.${envName}] section (${config.path})`);
  }
  return env.d1.length ? env.d1 : config.d1;
}

/** The worker name for a chosen environment. */
export function workerNameFor(config, envName) {
  if (!envName) return config.name;
  const env = config.envs[envName];
  return (env && env.name) || config.name;
}

/**
 * Parse the target flags.
 *
 * `--local` and `--remote` say WHERE; `--db` says WHICH database; `--config`
 * and `--env` say which configuration the database must come from.
 */
export function parseTarget(argv) {
  const out = {
    mode: null, database: null, config: null, env: null,
    apply: false, help: false,
  };
  // The two modes are tracked separately, because a single variable cannot
  // hold "both" - and "both" is exactly what has to be refused.
  let local = false;
  let remote = false;
  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    if (arg === '--local') local = true;
    else if (arg === '--remote') remote = true;
    else if (arg === '--db') out.database = argv[++i];
    else if (arg === '--config') out.config = argv[++i];
    else if (arg === '--env') out.env = argv[++i];
    else if (arg === '--apply') out.apply = true;
    else if (arg === '--help' || arg === '-h') out.help = true;
  }
  if (local && remote) {
    throw new TargetError('--local and --remote cannot both be given');
  }
  out.mode = local ? MODE_LOCAL : (remote ? MODE_REMOTE : null);
  if (out.apply && out.mode === null) {
    throw new TargetError(
      '--apply needs a target: --local, or --remote with --db and --config');
  }
  if (out.database !== null && out.database.trim() === '') {
    throw new TargetError('--db needs a database name');
  }
  return out;
}

/**
 * Is this name a staging name?
 *
 * The convention is the suffix `-staging`, and it is checked rather than
 * assumed: a name that ends in `-staging` is staging, anything else is
 * production. The classification is printed before every write, so a mistake
 * here is visible rather than silent.
 */
export function classify(workerName, databaseName) {
  const staging = [workerName, databaseName]
    .filter(Boolean)
    .some((n) => String(n).toLowerCase().endsWith('-staging'));
  return staging ? 'staging' : 'production';
}

/**
 * Resolve a target. Returns null when no database write was asked for, so a
 * caller can do file-only work without touching a database.
 *
 * `cwd` is the directory the configuration is looked up in.
 */
export function resolveTarget(argv, { cwd = process.cwd() } = {}) {
  const flags = parseTarget(argv);
  if (flags.help) return { ...flags, write: false, reason: 'help' };

  const configPath = flags.config
    ? (isAbsolute(flags.config) ? flags.config : resolve(cwd, flags.config))
    : resolve(cwd, 'wrangler.toml');

  // A database name was named, so the configuration has to say what it is.
  // Reading the configuration is not a write and is safe even with no target.
  const needsConfig = flags.database !== null || flags.mode === MODE_REMOTE;
  if (!needsConfig && flags.mode === null) {
    return {
      ...flags, write: false, reason: 'no target was named',
      config: null, worker: null, database: null, id: null, kind: null,
    };
  }

  const config = readConfig(configPath);
  const bindings = bindingsFor(config, flags.env);
  const worker = workerNameFor(config, flags.env);

  if (flags.mode === MODE_REMOTE && flags.database === null) {
    throw new TargetError(
      'a remote write must name the database: --db <name> (and the --config '
      + 'that declares it)');
  }

  const database = flags.database
    ?? (bindings.length === 1 ? bindings[0].database_name : null);
  if (!database) {
    throw new TargetError(
      'the database could not be determined: name it with --db');
  }

  const binding = bindings.find((b) => b.database_name === database);
  if (!binding) {
    throw new TargetError(
      `the configuration ${configPath} has no D1 binding named ${database} `
      + `(it declares: ${bindings.map((b) => b.database_name).join(', ') || 'none'})`);
  }
  if (!binding.database_id) {
    throw new TargetError(
      `the D1 binding ${database} in ${configPath} has no database_id`);
  }
  if (!worker) {
    throw new TargetError(`the configuration ${configPath} names no worker`);
  }

  return {
    ...flags,
    write: true,
    mode: flags.mode ?? MODE_REMOTE,
    config: configPath,
    worker,
    database,
    id: binding.database_id,
    kind: flags.mode === MODE_LOCAL ? MODE_LOCAL : classify(worker, database),
  };
}

/** The wrangler arguments for a resolved target. */
export function wranglerArgs(target, { file, database = target.database, config = target.config } = {}) {
  const args = ['d1', 'execute', database, target.mode === MODE_LOCAL ? '--local' : '--remote'];
  if (file) args.push('--file', file);
  if (config) args.push('--config', config);
  if (target.env) args.push('--env', target.env);
  return args;
}

/** One line describing the target, for printing before a write. */
export function describe(target) {
  if (!target || !target.write) return 'no database';
  if (target.mode === MODE_LOCAL) {
    return `the LOCAL database ${target.database} (config ${target.config})`;
  }
  const kind = String(target.kind || 'unknown').toUpperCase();
  return `the ${kind} database ${target.database} `
    + `(worker ${target.worker}, config ${target.config})`;
}
