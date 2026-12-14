// Copies existing uploads from the local `uploads` volume to R2 under the same
// keys, so resources uploaded or seeded with STORAGE_DRIVER=local still open
// with STORAGE_DRIVER=r2. Run from studenthub-infrastructure, with the stack up:
//
//   docker compose exec -T backend node - < scripts/copy-uploads-to-r2.js           # check only
//   docker compose exec -T backend node - --apply < scripts/copy-uploads-to-r2.js   # copy
//
// Safe to re-run: files already in R2 with the right size are skipped. Nothing is
// deleted, locally or in R2, and the database is only read. Works with either
// STORAGE_DRIVER, because it opens both disks itself.

const { createHash } = require('node:crypto');
const { LocalDisk, S3Disk } = require('@nestjs/storage');
const { PrismaClient } = require('@prisma/client');

// Same types as mimeOf() in backend-v2/src/resources/resources.service.ts.
const OFFICE = 'application/vnd.openxmlformats-officedocument';
const MIME = {
  pdf: 'application/pdf',
  docx: `${OFFICE}.wordprocessingml.document`,
  pptx: `${OFFICE}.presentationml.presentation`,
  csv: 'text/csv',
};

const APPLY = process.argv.includes('--apply');
const CONCURRENCY = 4;

function requireEnv(name) {
  const value = process.env[name];
  if (!value) throw new Error(`${name} is not set in backend-v2/.env`);
  return value;
}

async function main() {
  const local = new LocalDisk({ root: process.env.UPLOAD_DIR ?? 'upload' });
  const r2 = new S3Disk({
    bucket: requireEnv('R2_BUCKET'),
    region: 'auto',
    endpoint: requireEnv('R2_ENDPOINT'),
    credentials: {
      accessKeyId: requireEnv('R2_ACCESS_KEY_ID'),
      secretAccessKey: requireEnv('R2_SECRET_ACCESS_KEY'),
    },
  });

  const prisma = new PrismaClient();
  let rows;
  try {
    rows = await prisma.resource.findMany({
      select: {
        fileKey: true,
        fileName: true,
        fileType: true,
        checksumSha256: true,
      },
      orderBy: { createdAt: 'asc' },
    });
  } finally {
    await prisma.$disconnect();
  }

  // One listing instead of one request per file.
  const remote = new Map();
  for await (const entry of r2.listAll()) remote.set(entry.key, entry.size);

  const count = { present: 0, copied: 0, toCopy: 0, missing: 0, failed: 0 };

  async function handle(row) {
    const key = row.fileKey;
    if (!(await local.exists(key))) {
      // Uploaded after the switch to R2: it never had a local copy.
      if (remote.has(key)) {
        count.present++;
        return;
      }
      count.missing++;
      console.log(`MISSING  ${key}  (${row.fileName}): not on this server or in R2`);
      return;
    }

    const bytes = await local.getBuffer(key);
    if (remote.get(key) === bytes.byteLength) {
      count.present++;
      return;
    }
    const sum = createHash('sha256').update(bytes).digest('hex');
    if (row.checksumSha256 && sum !== row.checksumSha256) {
      throw new Error('local file does not match its database checksum; not copied');
    }
    if (!APPLY) {
      count.toCopy++;
      return;
    }

    await r2.put(key, bytes, {
      contentType: MIME[row.fileType] ?? 'application/octet-stream',
    });
    const stored = await r2.stat(key);
    if (stored.size !== bytes.byteLength) {
      throw new Error(`R2 has ${stored.size} bytes, expected ${bytes.byteLength}`);
    }
    count.copied++;
    if (count.copied % 50 === 0) console.log(`copied ${count.copied} ...`);
  }

  const queue = rows.values();
  await Promise.all(
    Array.from({ length: CONCURRENCY }, async () => {
      for (const row of queue) {
        try {
          await handle(row);
        } catch (error) {
          count.failed++;
          console.log(`FAILED   ${row.fileKey}: ${error.message}`);
        }
      }
    }),
  );

  console.log(`\nResources in the database: ${rows.length}`);
  console.log(`Already in R2:             ${count.present}`);
  console.log(
    APPLY
      ? `Copied now:                ${count.copied}`
      : `Would be copied:           ${count.toCopy}`,
  );
  console.log(`Missing everywhere:        ${count.missing}`);
  console.log(`Failed:                    ${count.failed}`);
  if (!APPLY) console.log('\nCheck only: nothing was copied. Add --apply to copy.');
  if (count.failed) process.exitCode = 1;
}

main().catch((error) => {
  console.error(`FAILED: ${error.message}`);
  process.exitCode = 1;
});
