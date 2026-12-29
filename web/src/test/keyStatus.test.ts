import { describe, expect, it } from 'vitest';
import { keyStatusLabel } from '@/features/account/keyStatus';

describe('keyStatusLabel', () => {
  it('区分有效 / 过期 / 自己撤销 / 管理员吊销', () => {
    expect(keyStatusLabel({ status: 'active', revoked_by_admin: false })).toBe('有效');
    expect(keyStatusLabel({ status: 'expired', revoked_by_admin: false })).toBe('已过期');
    expect(keyStatusLabel({ status: 'revoked', revoked_by_admin: false })).toBe('已撤销');
    expect(keyStatusLabel({ status: 'revoked', revoked_by_admin: true })).toBe('管理员已吊销');
  });
});
