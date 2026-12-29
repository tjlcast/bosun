import type { ApiKey } from '@/api/auth';

/** key 状态的中文：过期的 key 认证一律失败；被管理员吊销的单独标出来，主人一眼知道不是自己撤的 */
export const keyStatusLabel = (k: Pick<ApiKey, 'status' | 'revoked_by_admin'>) => {
  if (k.status === 'active') return '有效';
  if (k.status === 'expired') return '已过期';
  return k.revoked_by_admin ? '管理员已吊销' : '已撤销';
};
