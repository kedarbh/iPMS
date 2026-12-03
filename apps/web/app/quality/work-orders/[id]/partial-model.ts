import type { SubmissionDetail } from '../../../lib/qc-api';

const items = (n: number) => `${n} item${n === 1 ? '' : 's'}`;

/**
 * Where a partial submission sits in the whole checklist, in a sentence:
 * how much it carries, what QC approved before it, and what is still left.
 * Null for a full submission.
 */
export function partialSummary(submission: Pick<SubmissionDetail, 'isPartial' | 'responses' | 'progress'>): string | null {
  if (!submission.isPartial) return null;
  const sent = submission.responses.length;
  const total = submission.progress?.itemCount ?? null;
  const earlier = submission.progress?.approvedEarlier.length ?? 0;
  if (total === null || total === 0) return `Partial submission: ${items(sent)} sent for review. The rest of the checklist is still in progress.`;
  const left = Math.max(total - earlier - sent, 0);
  return [
    `Partial submission: ${sent} of ${items(total)}.`,
    earlier > 0 ? `${items(earlier)} approved earlier.` : null,
    left > 0 ? `${items(left)} still with the engineer.` : 'This covers the rest of the checklist.',
  ].filter(Boolean).join(' ');
}
