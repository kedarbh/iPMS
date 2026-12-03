import { beforeEach, describe, expect, it, vi } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';

const listWorkOrders = vi.fn();
const getMyProfile = vi.fn();
const listRequests = vi.fn();
vi.mock('../lib/work-order-api', () => ({ listWorkOrders }));
vi.mock('../lib/finance-api', () => ({ listRequests }));
vi.mock('../lib/user-api', () => ({ getMyProfile }));
vi.mock('../shell', () => ({
  Sidebar: () => null, TopActions: () => null, StatePage: ({ title }: { title: string }) => <h1>{title}</h1>,
}));

const { EngineerOverview } = await import('./engineer-overview');

beforeEach(() => {
  listWorkOrders.mockReset().mockResolvedValue({ state: 'unavailable', status: 503, message: 'down' });
  getMyProfile.mockReset().mockResolvedValue({ state: 'ready', data: { fullName: 'Sita Rai' } });
  listRequests.mockReset().mockResolvedValue({ state: 'ready', data: { items: [], total: 0, page: 1, limit: 100 } });
});

const render = async (canViewFinance: boolean) => renderToStaticMarkup(await EngineerOverview({ canViewFinance }));

describe('EngineerOverview', () => {
  it('links to finance for an engineer who may use it', async () => {
    const out = await render(true);
    expect(out).toContain('Finance requests');
    expect(out).toContain('href="/finance"');
  });

  it('shows no finance link for an engineer whose company handles their money', async () => {
    const out = await render(false);
    expect(out).not.toContain('Finance requests');
    expect(out).not.toContain('href="/finance"');
    expect(out).toContain('Your work');
    expect(out).not.toContain('Advances and settlements');
    expect(listRequests).not.toHaveBeenCalled();
  });

  it('sums up every advance and links each open one to its settlement', async () => {
    const advance = {
      id: 'adv-1', number: 'FIN-0042', kind: 'ADVANCE', status: 'PAID', projectCode: 'KOS', purpose: 'Site cement',
      requestedAmount: '20000.00', approvedAmount: '15000.00',
      balance: { paid: '15000.00', applied: '2000.00', cashReturned: '1000.00', outstanding: '12000.00', status: 'PARTIALLY_SETTLED' },
      settlementDueOn: '2020-01-08',
    };
    const settlement = {
      id: 'set-1', number: 'FIN-0043', kind: 'SETTLEMENT', status: 'PENDING_PM', projectCode: 'KOS', purpose: 'Cement bills',
      requestedAmount: '4000.00', approvedAmount: null, advanceId: 'adv-1',
    };
    listRequests.mockImplementation(async (filter: { kind?: string }) => {
      const items = filter.kind === 'ADVANCE' ? [advance] : [settlement, advance];
      return { state: 'ready', data: { items, total: items.length, page: 1, limit: 100 } };
    });
    const out = await render(true);
    expect(listRequests).toHaveBeenCalledWith(expect.objectContaining({ view: 'mine', kind: 'ADVANCE', status: 'PAID' }));
    expect(out).toContain('Advances and settlements');
    expect(out).toContain('15,000.00');
    expect(out).toContain('2,000.00');
    expect(out).toContain('1,000.00');
    expect(out).toContain('NPR 12,000.00 overdue');
    expect(out).toContain('1 settlement worth NPR 4,000.00 in approval');
    expect(out).toContain('Overdue since 08 Jan 2020');
    expect(out).toContain('href="/finance/new?kind=SETTLEMENT&amp;advanceId=adv-1"');
  });

  it('reads every page of paid advances so the totals are complete', async () => {
    const row = (i: number) => ({
      id: `adv-${i}`, number: `FIN-${i}`, kind: 'ADVANCE', status: 'PAID', projectCode: 'KOS', purpose: 'Cement',
      requestedAmount: '100.00', approvedAmount: '100.00',
      balance: { paid: '100.00', applied: '100.00', cashReturned: '0.00', outstanding: '0.00', status: 'CLOSED' },
    });
    listRequests.mockImplementation(async (filter: { kind?: string; page?: number }) => {
      if (filter.kind !== 'ADVANCE') return { state: 'ready', data: { items: [], total: 0, page: 1, limit: 100 } };
      const start = ((filter.page ?? 1) - 1) * 100;
      const items = Array.from({ length: Math.max(0, Math.min(100, 150 - start)) }, (_, i) => row(start + i));
      return { state: 'ready', data: { items, total: 150, page: filter.page ?? 1, limit: 100 } };
    });
    const out = await render(true);
    expect(out).toContain('15,000.00');
    expect(out).toContain('150 advances, 0 open');
  });

  it('says so when finance does not answer, without hiding the work orders', async () => {
    listRequests.mockResolvedValue({ state: 'unavailable', status: 503, message: 'down' });
    const out = await render(true);
    expect(out).toContain('Finance did not answer');
    expect(out).toContain('Your work');
  });
});
