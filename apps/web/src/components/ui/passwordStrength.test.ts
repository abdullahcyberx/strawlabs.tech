import { describe, expect, it } from 'vitest';
import { estimatePasswordStrength } from './passwordStrength';
import { registerSchema } from '@strawlabs/shared';
const form = { username: 'test_user', displayName: 'Test User', email: 'test@example.invalid' };
describe('participant password rules', () => {
  it('accepts eight lowercase characters without complexity requirements', () => {
    expect(registerSchema.safeParse({ ...form, password: 'meadowly' }).success).toBe(true);
  });
  it('rejects fewer than eight Unicode characters and more than 72 bytes', () => {
    for (const password of ['abcdefg', '😀😀😀😀', 'é'.repeat(37), 'a'.repeat(73)]) {
      expect(registerSchema.safeParse({ ...form, password }).success).toBe(false);
    }
    expect(registerSchema.safeParse({ ...form, password: 'é'.repeat(36) }).success).toBe(true);
  });
  it('rates short and obvious passwords weak but does not enforce meter results', () => {
    expect(estimatePasswordStrength('abc').level).toBe(1);
    expect(estimatePasswordStrength('password123456').level).toBe(1);
    expect(estimatePasswordStrength('meadowly').level).toBe(2);
    expect(estimatePasswordStrength('quiet meadow river').level).toBe(3);
  });
});
