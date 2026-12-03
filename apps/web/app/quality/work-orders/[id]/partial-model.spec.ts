import { describe, expect, it } from 'vitest';
import { partialSummary } from './partial-model';

const responses = (n: number) => Array.from({ length: n }, () => ({})) as never;

describe('partialSummary', () => {
  it('says nothing for a full submission', () => {
    expect(partialSummary({ isPartial: false, responses: responses(3), progress: { itemCount: 3, approvedEarlier: [] } })).toBeNull();
  });

  it('counts what was sent, approved earlier and still left', () => {
    expect(partialSummary({ isPartial: true, responses: responses(4), progress: { itemCount: 12, approvedEarlier: ['a', 'b', 'c'] } }))
      .toBe('Partial submission: 4 of 12 items. 3 items approved earlier. 5 items still with the engineer.');
  });

  it('notes when a partial submission covers the rest', () => {
    expect(partialSummary({ isPartial: true, responses: responses(2), progress: { itemCount: 3, approvedEarlier: ['a'] } }))
      .toBe('Partial submission: 2 of 3 items. 1 item approved earlier. This covers the rest of the checklist.');
  });

  it('still says it is partial without the checklist size', () => {
    expect(partialSummary({ isPartial: true, responses: responses(1) })).toBe('Partial submission: 1 item sent for review. The rest of the checklist is still in progress.');
  });
});
