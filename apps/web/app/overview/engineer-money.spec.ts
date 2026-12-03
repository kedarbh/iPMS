import { describe, expect, it } from 'vitest';
import type { AdvanceBalance, ListedRequest } from '../lib/finance-api';
import { advanceSplit, engineerMoney, kathmanduToday } from './engineer-money';

const request = (over: Partial<ListedRequest>): ListedRequest => ({
  id: 'r', number: 'FIN-1', kind: 'ADVANCE', status: 'PAID', revision: 1, entryStatus: null,
  projectId: 'p', projectCode: 'KOS', projectName: 'Kosi', workOrderId: null, categoryId: 'c', requesterId: 'u',
  advanceId: null, purpose: 'Cement', requestedAmount: '5000.00', approvedAmount: null, appliedAmount: null,
  submittedAt: null, createdAt: '2026-11-01T00:00:00Z', updatedAt: '2026-11-01T00:00:00Z', ...over,
});

const balance = (paid: string, applied: string, cashReturned: string, outstanding: string, status: AdvanceBalance['status']): AdvanceBalance =>
  ({ paid, applied, cashReturned, outstanding, status });

describe('engineerMoney', () => {
  it('adds up the cash still out on paid advances, overdue first', () => {
    const paid: ListedRequest[] = [
      request({ id: 'a', approvedAmount: '4000.00', balance: balance('4000.00', '1000.00', '0.00', '3000.00', 'PARTIALLY_SETTLED'), settlementDueOn: '2026-12-02' }),
      request({ id: 'b', requestedAmount: '10000.00', balance: balance('10000.00', '0.00', '0.00', '10000.00', 'PAID'), settlementDueOn: '2026-11-20' }),
      request({ id: 'c', requestedAmount: '2500.50' }),
    ];
    const money = engineerMoney([], paid, '2026-11-27');
    expect(money.advances.map((a) => a.id)).toEqual(['b', 'a', 'c']);
    expect(money.overdue).toBe(1);
    expect(money.advances[0]?.due?.overdue).toBe(true);
    // c has no balance: the whole advance counts as still out.
    expect(money.summary.withYou).toBe('15500.50');
    expect(money.summary.overdue).toBe('10000.00');
  });

  it('sums every advance received into settled, returned and still with you', () => {
    const paid: ListedRequest[] = [
      request({ id: 'closed', balance: balance('5000.00', '4200.00', '800.00', '0.00', 'CLOSED') }),
      request({ id: 'open', balance: balance('3000.00', '1000.00', '500.50', '1499.50', 'PARTIALLY_SETTLED'), settlementDueOn: '2026-12-10' }),
    ];
    const mine = [
      request({ id: 's1', kind: 'SETTLEMENT', status: 'PENDING_DIRECTOR', requestedAmount: '1200.00', advanceId: 'open' }),
      request({ id: 'r1', kind: 'REIMBURSEMENT', status: 'PENDING_PM', requestedAmount: '300.00' }),
    ];
    const { summary } = engineerMoney(mine, paid, '2026-11-27');
    expect(summary).toEqual({
      count: 2, received: '8000.00', settled: '5200.00', returned: '1300.50', withYou: '1499.50', overdue: '0.00',
      inReview: { count: 1, amount: '1200.00' },
    });
  });

  it('leaves out closed advances and anything not yet paid', () => {
    const requests = [
      request({ id: 'pending', status: 'PENDING_PM', requestedAmount: '700.00' }),
      request({ id: 'reimb', kind: 'REIMBURSEMENT', status: 'PENDING_FINANCE', requestedAmount: '300.00', approvedAmount: '250.00' }),
      request({ id: 'back', kind: 'REIMBURSEMENT', status: 'RETURNED' }),
      request({ id: 'draft', status: 'DRAFT' }),
    ];
    const paid = [request({ id: 'closed', balance: balance('5000.00', '5000.00', '0.00', '0.00', 'CLOSED'), settlementDueOn: '2026-11-01' })];
    const money = engineerMoney(requests, paid, '2026-11-27');
    expect(money.advances).toEqual([]);
    expect(money.summary.withYou).toBe('0.00');
    expect(money.summary.count).toBe(1);
    expect(money.inApproval).toEqual({ count: 2, amount: '950.00' });
    expect(money.returned.map((r) => r.id)).toEqual(['back']);
    expect(money.drafts).toBe(1);
  });
});

describe('advanceSplit', () => {
  const summary = { count: 3, received: '300.00', settled: '100.00', returned: '100.00', withYou: '100.00', overdue: '40.00', inReview: { count: 0, amount: '0.00' } };

  it('splits what was received into shares that add up to 100', () => {
    const split = advanceSplit({ ...summary, received: '1000.00', settled: '655.00', returned: '102.00', withYou: '243.00', overdue: '100.00' });
    // 65.5, 10.2, 14.3 and 10.0: the one point left over goes to the largest remainder.
    expect(split.map((p) => [p.key, p.share])).toEqual([['settled', 66], ['returned', 10], ['open', 14], ['overdue', 10]]);
    expect(split.find((p) => p.key === 'open')?.amount).toBe('143.00');
  });

  it('leaves out empty parts, and is empty when nothing was received', () => {
    expect(advanceSplit({ ...summary, returned: '0.00', withYou: '0.00', overdue: '0.00', settled: '300.00' }).map((p) => p.key)).toEqual(['settled']);
    expect(advanceSplit({ ...summary, received: '0.00' })).toEqual([]);
  });
});

describe('kathmanduToday', () => {
  it('rolls over to the next day at midnight Nepal time, not UTC', () => {
    expect(kathmanduToday(new Date('2026-11-27T18:00:00Z'))).toBe('2026-11-27');
    expect(kathmanduToday(new Date('2026-11-27T18:20:00Z'))).toBe('2026-11-28');
  });
});
