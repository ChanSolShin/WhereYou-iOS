// 회원정보 입력 전 이탈한 임시 계정 정리
// - 이메일 가입: 전화번호 인증 후 이메일/비밀번호 연결 전 이탈 (5분)
// - 소셜 가입: 소셜 로그인 후 회원정보 입력 전 이탈 (30분, tempUsers.provider 있음)
// users 문서가 없으면 가입 미완료로 보고 Auth 계정 삭제
// 남겨 두면 해당 소셜 계정을 나중에 마이페이지에서 기존 계정에 연결할 수 없음
//
// 가입 완료와 계정 삭제가 동시에 일어나지 않도록 tempUsers/{uid}를 기준으로 처리
// - 서버: 트랜잭션에서 users 문서가 없을 때만 status: "deleting"을 기록(삭제 확정)한 뒤 Auth 계정 삭제
// - 앱: 가입 완료 트랜잭션에서 삭제 확정 상태면 중단, 보안 규칙도 삭제 확정 상태의 users 문서 생성 거부
// - 삭제 후에도 기존 ID 토큰(최대 1시간 유효)으로 가입이 완료되지 않도록 삭제 표시를 일정 시간 유지

const { HttpsError } = require('firebase-functions/v2/https');

const EMAIL_SIGNUP_TTL_MS = 5 * 60 * 1000;
const SOCIAL_SIGNUP_TTL_MS = 30 * 60 * 1000;
const DELETED_MARKER_TTL_MS = 2 * 60 * 60 * 1000;
const DELETING_STATUS = 'deleting';

function tempAccountTtl(data) {
  return data.provider ? SOCIAL_SIGNUP_TTL_MS : EMAIL_SIGNUP_TTL_MS;
}

// Firestore Timestamp, Date 모두 밀리초로 변환
function toMillis(value) {
  if (!value) return null;
  if (typeof value.toMillis === 'function') return value.toMillis();
  if (typeof value.toDate === 'function') return value.toDate().getTime();
  if (value instanceof Date) return value.getTime();
  return null;
}

// 삭제 확정: users 문서가 없을 때만 tempUsers에 삭제 확정 상태 기록
// 가입 완료(users 생성)와 같은 시점에 둘 다 성공하지 않도록 트랜잭션으로 처리
// 반환값: true면 삭제 진행, false면 가입이 완료된 계정
async function claimTempAccountDeletion(db, uid, now) {
  const userRef = db.collection('users').doc(uid);
  const tempRef = db.collection('tempUsers').doc(uid);
  return db.runTransaction(async (transaction) => {
    const [userDoc] = await Promise.all([transaction.get(userRef), transaction.get(tempRef)]);
    if (userDoc.exists) return false;
    transaction.set(tempRef, { uid, status: DELETING_STATUS, deletingAt: new Date(now) }, { merge: true });
    return true;
  });
}

// Auth 계정 삭제 후 삭제 완료 시간 기록 (삭제 표시 유지 기간 기준)
async function deleteClaimedAccount({ db, auth, uid, now }) {
  try {
    await auth.deleteUser(uid);
  } catch (error) {
    // 앱에서 가입 취소로 이미 삭제한 경우
    if (error.code !== 'auth/user-not-found') throw error;
  }
  await db.collection('tempUsers').doc(uid).set({ authDeletedAt: new Date(now) }, { merge: true });
}

async function cleanupTempAccounts({ db, auth, now = Date.now(), logger = console }) {
  const snapshot = await db.collection('tempUsers').get();
  const deletedUids = [];

  for (const doc of snapshot.docs) {
    const data = doc.data() || {};
    const uid = doc.id;
    try {
      if (data.status === DELETING_STATUS) {
        const authDeletedAt = toMillis(data.authDeletedAt);
        if (authDeletedAt === null) {
          // 삭제 확정 후 계정 삭제가 실패했던 경우 다시 삭제
          await deleteClaimedAccount({ db, auth, uid, now });
          deletedUids.push(uid);
          logger.log(`🗑️ 임시 계정 삭제됨 (재시도): ${uid}`);
        } else if (now - authDeletedAt >= DELETED_MARKER_TTL_MS) {
          // 기존 ID 토큰이 만료된 뒤 삭제 표시 정리
          await doc.ref.delete();
        }
        continue;
      }

      const createdAt = toMillis(data.createdAt);
      if (createdAt === null || now - createdAt < tempAccountTtl(data)) continue;

      const claimed = await claimTempAccountDeletion(db, uid, now);
      if (!claimed) {
        // 가입 완료 후 남은 문서
        await doc.ref.delete();
        continue;
      }
      await deleteClaimedAccount({ db, auth, uid, now });
      deletedUids.push(uid);
      logger.log(`🗑️ 임시 계정 삭제됨: ${uid}`);
    } catch (error) {
      logger.error(`❌ 임시 계정 정리 실패: ${uid}`, error);
    }
  }

  return { deletedUids };
}

// 앱에서 가입을 포기할 때 본인 임시 계정 즉시 삭제 (가입 취소, 기존 계정 안내, 재실행 정리)
// 앱의 계정 삭제는 로그인 후 약 5분이 지나면 거부되므로 Admin SDK로 삭제
// 가입이 완료된 계정(users 문서 있음)은 삭제하지 않음
function createDiscardTempAccountHandler({ db, auth, now = () => Date.now(), logger = console }) {
  return async (request) => {
    const uid = request.auth?.uid;
    if (!uid) throw new HttpsError('unauthenticated', '로그인이 필요합니다.');

    const time = now();
    const claimed = await claimTempAccountDeletion(db, uid, time);
    if (!claimed) {
      throw new HttpsError('failed-precondition', '가입이 완료된 계정은 삭제할 수 없습니다.');
    }

    await deleteClaimedAccount({ db, auth, uid, now: time });
    logger.log(`🗑️ 임시 계정 삭제됨 (앱 요청): ${uid}`);
    return { deleted: true };
  };
}

module.exports = {
  EMAIL_SIGNUP_TTL_MS,
  SOCIAL_SIGNUP_TTL_MS,
  DELETED_MARKER_TTL_MS,
  DELETING_STATUS,
  cleanupTempAccounts,
  createDiscardTempAccountHandler,
};
