import { addMoney, settlementStatus } from '../finance/model';
import type { FinanceRequest, ListedRequest } from '../lib/finance-api';

/** Pure rules behind the field engineer's "Advances and settlements" panel. */

const IN_APPROVAL = new Set<FinanceRequest['status']>(['PENDING_PM', 'PENDING_DIRECTOR', 'PENDING_FINANCE']);

export interface OpenAdvance {
  id: string; number: string; purpose: string; projectCode: string;
  outstanding: string;
  /** `YYYY-MM-DD`, or null when the detail could not be read. */
  dueOn: string | null;
  /** "Settle by 04 Dec 2026" / "Overdue since 20 Nov 2026"; null when the window is unknown. */
  due: { label: string; overdue: boolean } | null;
}

/** Where every advance paid to the engineer has gone. The four amounts add up: received = settled + returned + withYou. */
export interface AdvanceSummary {
  /** Paid advances, open and closed. */
  count: number;
  received: string;
  /** Spent against bills, by settlements finance has closed. */
  settled: string;
  /** Unspent cash handed back to finance. */
  returned: string;
  /** Still out: the sum of every open advance's balance. */
  withYou: string;
  /** The part of [withYou] on advances past their settle-by day. */
  overdue: string;
  /** Settlements sent and not yet closed: they lower [withYou] once finance settles them. */
  inReview: { count: number; amount: string };
}

export interface EngineerMoney {
  summary: AdvanceSummary;
  advances: OpenAdvance[];
  overdue: number;
  inApproval: { count: number; amount: string };
  /** Sent back by an approver: the engineer has to fix and resubmit. */
  returned: FinanceRequest[];
  drafts: number;
}

const requested = (r: FinanceRequest): string => r.approvedAmount ?? r.requestedAmount;

/** a − b for two-decimal amounts, where b is never more than a. */
function subMoney(a: string, b: string): string {
  const digits = (BigInt(a.replace('.', '')) - BigInt(b.replace('.', ''))).toString().padStart(3, '0');
  return `${digits.slice(0, -2)}.${digits.slice(-2)}`;
}

/**
 * `requests` is the engineer's own requests of every kind; `paid` is every
 * paid advance of theirs, each with the balance the list carries. `today` is
 * the calendar day (`YYYY-MM-DD`) the settle-by day is compared against, the
 * same comparison the request page makes. Advances are ordered soonest
 * settle-by day first, which puts overdue ones at the top.
 */
export function engineerMoney(requests: readonly FinanceRequest[], paid: readonly ListedRequest[], today: string): EngineerMoney {
  const advances: OpenAdvance[] = [];
  const received: string[] = [];
  const settled: string[] = [];
  const returned: string[] = [];
  for (const r of paid) {
    if (r.kind !== 'ADVANCE' || r.status !== 'PAID') continue;
    // Without the balance the best estimate is that the whole advance is still out.
    const amount = r.balance?.paid ?? requested(r);
    received.push(amount);
    settled.push(r.balance?.applied ?? '0.00');
    returned.push(r.balance?.cashReturned ?? '0.00');
    if (r.balance?.status === 'CLOSED') continue;
    advances.push({
      id: r.id, number: r.number, purpose: r.purpose, projectCode: r.projectCode,
      outstanding: r.balance?.outstanding ?? amount,
      dueOn: r.settlementDueOn ?? null,
      due: settlementStatus(r.settlementDueOn, r.balance, today),
    });
  }
  // Soonest settle-by day first, so overdue ones lead; unknown days go last.
  advances.sort((a, b) => (a.dueOn ?? '9999').localeCompare(b.dueOn ?? '9999'));

  const pending = requests.filter((r) => IN_APPROVAL.has(r.status));
  const reviewing = pending.filter((r) => r.kind === 'SETTLEMENT');
  const cashWithYou = addMoney('0.00', ...advances.map((a) => a.outstanding));
  return {
    summary: {
      count: received.length,
      received: addMoney('0.00', ...received),
      settled: addMoney('0.00', ...settled),
      returned: addMoney('0.00', ...returned),
      withYou: cashWithYou,
      overdue: addMoney('0.00', ...advances.filter((a) => a.due?.overdue).map((a) => a.outstanding)),
      inReview: { count: reviewing.length, amount: addMoney('0.00', ...reviewing.map(requested)) },
    },
    advances,
    overdue: advances.filter((a) => a.due?.overdue).length,
    inApproval: { count: pending.length, amount: addMoney('0.00', ...pending.map(requested)) },
    returned: requests.filter((r) => r.status === 'RETURNED'),
    drafts: requests.filter((r) => r.status === 'DRAFT').length,
  };
}

/** Today's calendar day in Kathmandu, where settle-by days are counted. */
export function kathmanduToday(now: Date): string {
  return now.toLocaleDateString('en-CA', { timeZone: 'Asia/Kathmandu' });
}

export interface SplitPart { key: 'settled' | 'returned' | 'open' | 'overdue'; label: string; amount: string; tone: 'green' | 'slate' | 'blue' | 'red'; share: number }

/**
 * The bar under the summary: what share of everything received was settled,
 * returned, and is still out (on time, then overdue). Empty parts are left
 * out. Shares are whole percent, rounded so they add up to 100.
 */
export function advanceSplit(s: AdvanceSummary): SplitPart[] {
  const cents = (a: string) => Number(BigInt(a.replace('.', '')));
  const total = cents(s.received);
  if (total <= 0) return [];
  const onTime = subMoney(s.withYou, s.overdue);
  const parts = [
    { key: 'settled', label: 'Settled with bills', amount: s.settled, tone: 'green', value: cents(s.settled) },
    { key: 'returned', label: 'Returned in cash', amount: s.returned, tone: 'slate', value: cents(s.returned) },
    { key: 'open', label: 'With you, not yet due', amount: onTime, tone: 'blue', value: cents(onTime) },
    { key: 'overdue', label: 'With you, overdue', amount: s.overdue, tone: 'red', value: cents(s.overdue) },
  ] as const;
  const shown = parts.filter((p) => p.value > 0);
  // Largest remainder, so the shares always add up to 100.
  const raw = shown.map((p) => (p.value / total) * 100);
  const shares = raw.map(Math.floor);
  let left = 100 - shares.reduce((a, b) => a + b, 0);
  for (const i of raw.map((r, i) => [r - Math.floor(r), i] as const).sort((a, b) => b[0] - a[0]).map(([, i]) => i)) {
    if (left <= 0) break;
    shares[i]! += 1; left -= 1;
  }
  return shown.map((p, i) => ({ key: p.key, label: p.label, amount: p.amount, tone: p.tone, share: shares[i]! }));
}
