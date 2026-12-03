import { describe, expect, it } from 'vitest';
import { ROLE_TOURS, tourFor, tourSeenKey } from './product-tour-steps';

const text = (home: keyof typeof ROLE_TOURS) =>
  ROLE_TOURS[home].steps.map((s) => `${s.title} ${s.content} ${s.selector ?? ''}`).join(' ').toLowerCase();

describe('role tours', () => {
  it('keeps money out of the field engineer tour', () => {
    expect(text('engineer')).not.toMatch(/financ|advance|claim|disburse|voucher|payment|expense/);
    expect(text('engineer')).toMatch(/work order/);
  });

  it('keeps checklists and QC review out of the finance tour', () => {
    expect(text('finance')).not.toMatch(/checklist|work order|qc/);
    expect(text('finance')).toMatch(/pay/);
  });

  it('gives a viewer nothing to approve', () => {
    expect(text('viewer')).not.toMatch(/approve your|your approval|queue/);
  });

  it('opens every tour with a centred welcome', () => {
    for (const tour of Object.values(ROLE_TOURS)) {
      expect(tour.steps[0]?.selector).toBeUndefined();
      expect(tour.steps.length).toBeGreaterThan(2);
    }
  });

  it('falls back to the read-only tour for an unknown home', () => {
    expect(tourFor('nobody')).toBe(ROLE_TOURS.viewer);
    expect(tourFor('qc')).toBe(ROLE_TOURS.qc);
  });

  it('remembers the tour per home', () => {
    expect(tourSeenKey('engineer')).not.toBe(tourSeenKey('finance'));
  });
});
