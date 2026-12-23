// بديل tool/pg_test.sh على حاسوب بلا PostgreSQL ولا bash ولا صلاحية مدير (Windows): يشغّل PostgreSQL 16 مؤقتاً
// من حزمة npm، ويطبّق ترحيلات المدرسة والدليل مرتين ثم اختباراتهما، ثم يحذف القاعدة. لا يتصل بأي خادم بعيد.
// الاستعمال من جذر المستودع: node docs/loop/pg_test.mjs   (الحزم تُثبَّت في مجلد النظام المؤقت، لا في المستودع)
import { execSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync } from 'node:fs';
import { createServer } from 'node:net';
import { tmpdir } from 'node:os';
import { dirname, join, relative } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..', '..');
const deps = process.env.PGTEST_DEPS ?? join(tmpdir(), 'school-pgtest-deps');
const installed = (name) => existsSync(join(deps, 'node_modules', name, 'package.json'));
if (!installed('pg') || !installed('embedded-postgres')) {
  mkdirSync(deps, { recursive: true });
  execSync(`npm install --no-audit --no-fund --prefix "${deps}" pg@8 embedded-postgres@16.16.0-beta.19`, {
    stdio: 'inherit',
  });
}
const load = async (path) => (await import(pathToFileURL(join(deps, 'node_modules', path)).href)).default;
const pg = await load('pg/lib/index.js');
const EmbeddedPostgres = await load('embedded-postgres/dist/index.js');

const port = await new Promise((done, fail) => {
  const probe = createServer().once('error', fail);
  probe.listen(0, '127.0.0.1', () => {
    const free = probe.address().port;
    probe.close(() => done(free));
  });
});
const work = mkdtempSync(join(tmpdir(), 'school-pgtest-'));
const server = new EmbeddedPostgres({
  databaseDir: join(work, 'data'),
  user: 'postgres',
  password: 'local-test-only',
  port,
  persistent: false,
  initdbFlags: ['--encoding=UTF8', '--locale=C'],
  postgresFlags: ['-c', 'listen_addresses=127.0.0.1'],
  onLog: () => {},
  onError: () => {},
});

const read = (path) => readFileSync(path, 'utf8').replace(/^\uFEFF/, '').replace(/\r\n/g, '\n');
const files = (dir) =>
  readdirSync(join(root, dir))
    .filter((name) => name.endsWith('.sql'))
    .sort()
    .map((name) => join(root, dir, name));

async function run(database, label, text) {
  const client = new pg.Client({ host: '127.0.0.1', port, user: 'postgres', password: 'local-test-only', database });
  await client.connect();
  try {
    await client.query('set client_min_messages = warning');
    await client.query(text);
  } catch (error) {
    throw new Error(`${label}: ${error.message}${error.where ? `\n${error.where}` : ''}`);
  } finally {
    await client.end();
  }
}

async function suite(database, base) {
  await run('postgres', 'create database', `create database ${database} template template0 encoding 'UTF8'`);
  await run(database, 'auth shim', read(join(root, 'supabase/local/000_auth_shim.sql')));
  for (const file of files(`${base}/migrations`)) {
    // التطبيق مرتين يثبت أن الملف آمن عند إعادة التشغيل.
    for (let turn = 0; turn < 2; turn++) await run(database, relative(root, file), read(file));
  }
  for (const file of files(`${base}/tests`)) {
    console.log(`== ${relative(root, file)}`);
    // `\ir` من أوامر psql: يُدرج الملف المشار إليه مكانه.
    const text = read(file).replace(/^\\ir\s+(\S+).*$/gm, (_, path) => read(join(dirname(file), path)));
    await run(database, relative(root, file), text);
  }
}

let failed = false;
try {
  await server.initialise();
  await server.start();
  await suite('school_test', 'supabase');
  await suite('directory_test', 'directory/supabase');
  console.log('PG TESTS PASSED');
} catch (error) {
  failed = true;
  console.error(`PG TESTS FAILED\n${error?.message ?? error}`);
} finally {
  await server.stop().catch(() => {});
  rmSync(work, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
}
process.exitCode = failed ? 1 : 0;
