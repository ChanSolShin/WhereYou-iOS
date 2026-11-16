const test = require('node:test');
const assert = require('node:assert/strict');
const {
  EMAIL_SIGNUP_TTL_MS,
  SOCIAL_SIGNUP_TTL_MS,
  DELETED_MARKER_TTL_MS,
  DELETING_STATUS,
  cleanupTempAccounts,
  createDiscardTempAccountHandler,
} = require('../tempAccountCleanup');

const NOW = Date.UTC(2026, 10, 3, 12, 0, 0);
const minutesAgo = (minutes) => ({ toDate: () => new Date(NOW - minutes * 60 * 1000) });

function fakeServices({ tempUsers = {}, users = [], authUsers = [] }) {
  const tempRecords = new Map(Object.entries(tempUsers).map(([id, data]) => [id, { ...data }]));
  const userDocs = new Set(users);
  const authRecords = new Set(authUsers);
  const hooks = { afterTempQuery: null };

  const tempRef = (id) => ({
    async get() {
      return { exists: tempRecords.has(id), data: () => tempRecords.get(id) };
    },
    async set(data, options) {
      const base = options?.merge ? tempRecords.get(id) || {} : {};
      tempRecords.set(id, { ...base, ...data });
    },
    async delete() {
      tempRecords.delete(id);
    },
  });
  const userRef = (id) => ({
    async get() {
      return { exists: userDocs.has(id) };
    },
  });

  const db = {
    collection(name) {
      if (name === 'tempUsers') {
        return {
          async get() {
            const docs = [...tempRecords.entries()].map(([id, data]) => ({
              id,
              data: () => data,
              ref: tempRef(id),
            }));
            await hooks.afterTempQuery?.();
            return { docs };
          },
          doc: tempRef,
        };
      }
      return { doc: userRef };
    },
    async runTransaction(updateFunction) {
      return updateFunction({
        get: (ref) => ref.get(),
        set: (ref, data, options) => { ref.set(data, options); },
      });
    },
  };
  const auth = {
    async deleteUser(uid) {
      if (!authRecords.has(uid)) {
        const error = new Error('not found');
        error.code = 'auth/user-not-found';
        throw error;
      }
      authRecords.delete(uid);
    },
  };
  const logger = { log() {}, error() {} };
  return { db, auth, logger, tempRecords, authRecords, userDocs, hooks };
}

function assertDeletedMarker(record) {
  assert.equal(record?.status, DELETING_STATUS);
  assert.ok(record?.authDeletedAt instanceof Date);
}

test('deletes abandoned email signups after 5 minutes and social signups after 30 minutes', async () => {
  const services = fakeServices({
    tempUsers: {
      emailOld: { createdAt: minutesAgo(6) },
      emailNew: { createdAt: minutesAgo(4) },
      socialOld: { createdAt: minutesAgo(31), provider: 'google.com' },
      socialNew: { createdAt: minutesAgo(10), provider: 'apple.com' },
    },
    authUsers: ['emailOld', 'emailNew', 'socialOld', 'socialNew'],
  });

  const { deletedUids } = await cleanupTempAccounts({ ...services, now: NOW });

  assert.deepEqual(deletedUids.sort(), ['emailOld', 'socialOld']);
  assert.deepEqual([...services.authRecords].sort(), ['emailNew', 'socialNew']);
  assertDeletedMarker(services.tempRecords.get('emailOld'));
  assertDeletedMarker(services.tempRecords.get('socialOld'));
  assert.equal(services.tempRecords.get('emailNew').status, undefined);
  assert.equal(services.tempRecords.get('socialNew').status, undefined);
  assert.equal(EMAIL_SIGNUP_TTL_MS < SOCIAL_SIGNUP_TTL_MS, true);
});

test('keeps accounts that finished signup and only removes the leftover temp document', async () => {
  const services = fakeServices({
    tempUsers: { done: { createdAt: minutesAgo(60), provider: 'google.com' } },
    users: ['done'],
    authUsers: ['done'],
  });

  const { deletedUids } = await cleanupTempAccounts({ ...services, now: NOW });

  assert.deepEqual(deletedUids, []);
  assert.equal(services.authRecords.has('done'), true);
  assert.equal(services.tempRecords.has('done'), false);
});

test('keeps an account whose signup finished after the temp document query', async () => {
  const services = fakeServices({
    tempUsers: { racing: { createdAt: minutesAgo(31), provider: 'apple.com' } },
    authUsers: ['racing'],
  });
  services.hooks.afterTempQuery = () => { services.userDocs.add('racing'); };

  const { deletedUids } = await cleanupTempAccounts({ ...services, now: NOW });

  assert.deepEqual(deletedUids, []);
  assert.equal(services.authRecords.has('racing'), true);
  assert.equal(services.tempRecords.has('racing'), false);
});

test('records the deleting status before deleting the auth account', async () => {
  const services = fakeServices({
    tempUsers: { temp: { createdAt: minutesAgo(10) } },
    authUsers: ['temp'],
  });
  const statusesAtDelete = [];
  const deleteUser = services.auth.deleteUser;
  services.auth.deleteUser = async (uid) => {
    statusesAtDelete.push(services.tempRecords.get(uid)?.status);
    return deleteUser(uid);
  };

  await cleanupTempAccounts({ ...services, now: NOW });

  assert.deepEqual(statusesAtDelete, [DELETING_STATUS]);
});

test('records a deleted marker when the app already deleted the account', async () => {
  const services = fakeServices({
    tempUsers: { canceled: { createdAt: minutesAgo(40), provider: 'apple.com' } },
  });

  const { deletedUids } = await cleanupTempAccounts({ ...services, now: NOW });

  assert.deepEqual(deletedUids, ['canceled']);
  assertDeletedMarker(services.tempRecords.get('canceled'));
});

test('retries a claimed account whose deletion failed without stopping the rest', async () => {
  const services = fakeServices({
    tempUsers: {
      broken: { createdAt: minutesAgo(10) },
      ok: { createdAt: minutesAgo(10) },
    },
    authUsers: ['broken', 'ok'],
  });
  const deleteUser = services.auth.deleteUser;
  services.auth.deleteUser = async (uid) => {
    if (uid === 'broken') throw Object.assign(new Error('internal'), { code: 'auth/internal-error' });
    return deleteUser(uid);
  };

  const first = await cleanupTempAccounts({ ...services, now: NOW });

  assert.deepEqual(first.deletedUids, ['ok']);
  assert.equal(services.tempRecords.get('broken').status, DELETING_STATUS);
  assert.equal(services.tempRecords.get('broken').authDeletedAt, undefined);

  // 삭제 확정 상태라 가입이 완료되지 않은 채 다음 실행에서 다시 삭제
  services.auth.deleteUser = deleteUser;
  const second = await cleanupTempAccounts({ ...services, now: NOW + 5 * 60 * 1000 });

  assert.deepEqual(second.deletedUids, ['broken']);
  assert.equal(services.authRecords.has('broken'), false);
  assertDeletedMarker(services.tempRecords.get('broken'));
});

test('keeps the deleted marker until earlier ID tokens have expired', async () => {
  const services = fakeServices({
    tempUsers: { temp: { createdAt: minutesAgo(10) } },
    authUsers: ['temp'],
  });

  await cleanupTempAccounts({ ...services, now: NOW });
  await cleanupTempAccounts({ ...services, now: NOW + DELETED_MARKER_TTL_MS - 1 });
  assertDeletedMarker(services.tempRecords.get('temp'));

  await cleanupTempAccounts({ ...services, now: NOW + DELETED_MARKER_TTL_MS });
  assert.equal(services.tempRecords.has('temp'), false);
});

test('discard deletes the caller temp account immediately and keeps a deleted marker', async () => {
  const services = fakeServices({
    tempUsers: { temp: { createdAt: minutesAgo(1), provider: 'google.com' } },
    authUsers: ['temp'],
  });
  const handler = createDiscardTempAccountHandler({ ...services, now: () => NOW });

  const result = await handler({ auth: { uid: 'temp' } });

  assert.deepEqual(result, { deleted: true });
  assert.equal(services.authRecords.has('temp'), false);
  assertDeletedMarker(services.tempRecords.get('temp'));
});

test('discard never deletes an account that finished signup', async () => {
  const services = fakeServices({ users: ['member'], authUsers: ['member'] });
  const handler = createDiscardTempAccountHandler({ ...services, now: () => NOW });

  await assert.rejects(handler({ auth: { uid: 'member' } }), { code: 'failed-precondition' });
  assert.equal(services.authRecords.has('member'), true);
  assert.equal(services.tempRecords.has('member'), false);
});

test('discard requires sign-in and tolerates an already deleted account', async () => {
  const services = fakeServices({ tempUsers: { gone: { createdAt: minutesAgo(1) } } });
  const handler = createDiscardTempAccountHandler({ ...services, now: () => NOW });

  await assert.rejects(handler({}), { code: 'unauthenticated' });
  assert.deepEqual(await handler({ auth: { uid: 'gone' } }), { deleted: true });
  assertDeletedMarker(services.tempRecords.get('gone'));
});
