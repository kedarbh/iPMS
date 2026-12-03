'use client';
import { useState } from 'react';
import { FormError, RowAction, SubmitButton } from '../../../components/forms';
import { useActionStateWithToast } from '../../../components/toast';
import { EMPTY, type FormState } from '../../../lib/form-state';
import type { FinanceRequest } from '../../../lib/finance-api';
import { approveAction, cancelAction, cashReturnAction, payAction, rejectAction, remindAction, returnAction, submitAction } from '../../actions';
import { formatMoney, type RequestAction } from '../../model';

type Act = (state: FormState, form: FormData) => Promise<FormState>;
type Subject = Pick<FinanceRequest, 'id' | 'number' | 'kind' | 'status' | 'requestedAmount' | 'approvedAmount'>;

/** Today in Kathmandu as `YYYY-MM-DD`, the latest day a payment may carry. Mirrors kathmanduDay in @ipms/contracts. */
const today = (): string => new Date(Date.now() + 345 * 60_000).toISOString().slice(0, 10);

export function PaymentFields({ required }: { required: boolean }) {
  return (
    <div className="form-grid">
      <label className="field">How was it paid?
        <select name="mode" required={required} defaultValue="">
          <option value="" disabled={required}>{required ? 'Choose' : '—'}</option>
          <option value="BANK_TRANSFER">Bank transfer</option><option value="CASH">Cash</option>
          <option value="CHEQUE">Cheque</option><option value="MOBILE_WALLET">Mobile wallet (eSewa, Khalti)</option>
        </select>
      </label>
      <label className="field">Reference<input name="reference" required={required} maxLength={100} placeholder="Transaction or voucher number" /></label>
      <label className="field">Date<input name="paidOn" type="date" required={required} defaultValue={today()} max={today()} /></label>
      <label className="field">Note<input name="note" maxLength={500} /></label>
    </div>
  );
}

/**
 * Finance's settle form. The advance's outstanding balance against the
 * approved invoices decides what happens: invoices above it are paid out as
 * the excess, below it leave the engineer holding unspent cash, which Finance
 * can take back here and close the advance in the same step.
 */
function SettlementFields({ approved, difference }: { approved: string | null; difference: number | null }) {
  const [received, setReceived] = useState(false);
  if (difference === null) {
    return (
      <>
        <p className="form-note">Approved amount: <strong>{formatMoney(approved)}</strong>. Payment details are needed only if money is paid out.</p>
        <PaymentFields required={false} />
      </>
    );
  }
  if (difference < 0) {
    return (
      <>
        <p className="form-note">The invoices come to <strong>{formatMoney(approved)}</strong>, more than the advance has left. The excess of <strong>{formatMoney((-difference).toFixed(2))}</strong> is paid to the engineer.</p>
        <PaymentFields required />
      </>
    );
  }
  if (difference === 0) {
    return <p className="form-note">The invoices come to <strong>{formatMoney(approved)}</strong>, exactly what is outstanding. Confirming closes the advance; no money moves.</p>;
  }
  const unspent = formatMoney(difference.toFixed(2));
  return (
    <>
      <p className="form-note">The invoices come to <strong>{formatMoney(approved)}</strong>. The engineer still holds <strong>{unspent}</strong> of the advance.</p>
      <label className="field" style={{ flexDirection: 'row', alignItems: 'center', gap: 8 }}>
        <input type="checkbox" name="balanceReceived" value="yes" checked={received} onChange={(e) => setReceived(e.target.checked)} />
        {' '}The engineer has handed over the unspent {unspent}
      </label>
      <span className="hint">{received ? 'Recorded as cash returned against the advance, which then closes.' : 'Leave unticked to keep the balance open; it can be settled with more bills or returned later.'}</span>
      {received ? <PaymentFields required /> : null}
    </>
  );
}

/** One small form: hidden id, its fields, an error line and a button. */
function ActionForm({ action, id, success, title, children, button, tone = 'primary-button' }: {
  action: Act; id: string; success: string; title: string; children?: React.ReactNode; button: string; tone?: string;
}) {
  const [state, run] = useActionStateWithToast(action, EMPTY, success);
  return (
    <form action={run} className="panel-form finance-action">
      <h3>{title}</h3>
      <input type="hidden" name="id" value={id} />
      {children}
      <FormError state={state} />
      <SubmitButton className={tone}>{button}</SubmitButton>
    </form>
  );
}

const reason = (label: string) => (
  <label className="field">{label}<textarea name="comment" required maxLength={1000} rows={2} /></label>
);

/** Only the forms the viewer may use for this request right now; the service re-checks every one. */
export function ActionPanels({ request, actions, difference = null }: {
  request: Subject; actions: readonly RequestAction[];
  /** A settlement at Finance's step: outstanding on its advance less the approved invoices. Null when unknown. */
  difference?: number | null;
}) {
  if (actions.length === 0) return null;
  const has = (action: RequestAction): boolean => actions.includes(action);
  const director = request.status === 'PENDING_DIRECTOR';
  const settlement = request.kind === 'SETTLEMENT';

  return (
    <section className="panel finance-actions" aria-label="Actions">
      {has('edit') ? <a className="ghost-button" href={`/finance/requests/${request.id}/edit`}>Edit</a> : null}
      {has('submit') ? (
        <RowAction action={submitAction} hidden={{ id: request.id }} label="Submit for approval" success="Submitted" className="primary-button" />
      ) : null}
      {has('settle') ? <a className="primary-button" href={`/finance/new?kind=SETTLEMENT&advanceId=${request.id}`}>Settle this advance</a> : null}

      {has('approve') ? (
        <ActionForm action={approveAction} id={request.id} success="Approved" title="Approve" button="Approve">
          {director ? (
            <label className="field">Approved amount (NPR)
              <input name="amount" inputMode="decimal" placeholder={request.requestedAmount} />
              <span className="hint">Leave empty to approve {formatMoney(request.requestedAmount)}, or enter a lower amount.</span>
            </label>
          ) : null}
          <label className="field">Note (optional)<input name="comment" maxLength={1000} /></label>
        </ActionForm>
      ) : null}

      {has('pay') ? (
        <ActionForm action={payAction} id={request.id} success={settlement ? 'Settled' : 'Payment recorded'} title={settlement ? 'Settle' : 'Record payment'} button={settlement ? 'Confirm settlement' : 'Record payment'}>
          {settlement ? <SettlementFields approved={request.approvedAmount} difference={difference} /> : (
            <>
              <p className="form-note">Approved amount: <strong>{formatMoney(request.approvedAmount)}</strong>.</p>
              <PaymentFields required />
            </>
          )}
        </ActionForm>
      ) : null}

      {has('cashReturn') ? (
        <ActionForm action={cashReturnAction} id={request.id} success="Cash return recorded" title="Record returned cash" button="Record cash return">
          <label className="field">Amount returned (NPR)<input name="amount" inputMode="decimal" required /></label>
          <PaymentFields required />
        </ActionForm>
      ) : null}

      {has('remind') ? (
        <RowAction action={remindAction} hidden={{ id: request.id }} label="Send settlement reminder" success="Reminder sent" className="ghost-button" />
      ) : null}

      {has('return') ? (
        <ActionForm action={returnAction} id={request.id} success="Returned" title="Return to requester" button="Return to requester" tone="ghost-button">
          {reason('Why? The requester will see this.')}
        </ActionForm>
      ) : null}
      {has('reject') ? (
        <ActionForm action={rejectAction} id={request.id} success="Rejected" title="Reject" button="Reject" tone="danger-button">
          {reason('Why? This ends the request.')}
        </ActionForm>
      ) : null}

      {has('cancel') ? (
        <RowAction action={cancelAction} hidden={{ id: request.id }} label="Cancel request" confirm="Cancel this request? It will be withdrawn from approval." success="Cancelled" />
      ) : null}
    </section>
  );
}
