import { redirect } from 'next/navigation';
import { getCurrentUser, hasPermission } from './lib/iam-api';
import { AdminOverview } from './overview/admin-overview';
import { DirectorOverview } from './overview/director-overview';
import { EngineerOverview } from './overview/engineer-overview';
import { ManagerOverview } from './overview/manager-overview';
import { homeFor } from './overview/model';
import { QcOverview } from './overview/qc-overview';
import { ViewerOverview } from './overview/viewer-overview';

/**
 * One address, seven homes, chosen by role: managers land on their decision
 * queue (work orders and finance), QC on the review desk, Project Directors on
 * their portfolio, Finance on the finance workspace, engineers on their own
 * work and money, administrators on the organisation overview, and Viewers
 * and anyone without a recognised role on the read-only portfolio. Which home is a view
 * choice, never a boundary — every one reads through the gateway as the
 * signed-in person.
 */
export default async function OverviewPage({ searchParams }: { searchParams: Promise<{ log?: string; decided?: string }> }) {
  const viewer = await getCurrentUser();
  switch (viewer.state === 'ready' ? homeFor(viewer.data.roles) : 'viewer') {
    case 'manager': return <ManagerOverview />;
    case 'director': return <DirectorOverview decided={(await searchParams).decided} />;
    case 'qc': return <QcOverview />;
    case 'finance': redirect('/finance');
    case 'engineer': return <EngineerOverview canViewFinance={viewer.state === 'ready' && hasPermission(viewer.data, 'finance_request.view')} />;
    case 'admin': return <AdminOverview searchParams={searchParams} />;
    default: return <ViewerOverview />;
  }
}
