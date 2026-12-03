import type { HomeView } from '../overview/model';

/**
 * The first-visit tour, written per home. Each role is shown only the parts of
 * Axiom it works in, in the words of that work: an engineer hears about work
 * orders and QC, never about paying requests; finance hears about paying
 * requests, never about checklists.
 *
 * A step points at something on screen. When that thing is not there (a page
 * other than the overview, a phone with no sidebar, a menu item the person's
 * permissions hide) the step is skipped, so the tour never describes a control
 * the person cannot see. A step with no selector is a centred card.
 */
export interface TourStep {
  id: string;
  /** CSS selectors, tried in order; the first visible match is the target. */
  selector?: string;
  title: string;
  content: string;
  placement?: 'top' | 'bottom' | 'left' | 'right';
}

export interface RoleTour {
  /** How the role is named on the card, e.g. "Field engineer". */
  label: string;
  steps: readonly TourStep[];
}

/** Sidebar links, by the address they open. */
const nav = (href: string) => `.sidebar nav a[href="${href}"]`;
const BELL = '.notif-bell-btn';

export const ROLE_TOURS: Record<HomeView, RoleTour> = {
  engineer: {
    label: 'Field engineer',
    steps: [
      {
        id: 'welcome',
        title: 'Welcome to Axiom',
        content: 'You carry out the work orders assigned to you: fill in each checklist on site, attach photos, and submit it for QC review. This short tour shows where that happens.',
      },
      {
        id: 'work',
        selector: '#my-work',
        title: 'Your work',
        content: 'Work orders assigned to you. Anything QC returned for rework comes first, then the rest by due date. Open one to fill in its checklist.',
        placement: 'top',
      },
      {
        id: 'work-orders',
        selector: nav('/quality/work-orders'),
        title: 'Work orders',
        content: 'Every work order assigned to you, including the ones waiting for QC and the ones already approved.',
        placement: 'right',
      },
      {
        id: 'bell',
        selector: BELL,
        title: 'Notifications',
        content: 'You are told when QC approves a work order you submitted or returns it for rework.',
        placement: 'bottom',
      },
    ],
  },
  qc: {
    label: 'QC manager',
    steps: [
      {
        id: 'welcome',
        title: 'Welcome to Axiom',
        content: 'You own quality: review the work orders engineers submit, approve them or return them for rework, and keep the checklist templates up to date.',
      },
      {
        id: 'decisions',
        selector: '#decisions',
        title: 'Waiting for your review',
        content: 'Submitted work orders, oldest first. Open one to check the answers and photos, then approve it or return it with a reason.',
        placement: 'top',
      },
      {
        id: 'work-orders',
        selector: nav('/quality/work-orders'),
        title: 'Work orders',
        content: 'Every work order on your projects. The count shows how many are waiting for your review.',
        placement: 'right',
      },
      {
        id: 'templates',
        selector: nav('/quality/templates'),
        title: 'Checklist library',
        content: 'Build, import and publish the checklists engineers fill in on site.',
        placement: 'right',
      },
      {
        id: 'bell',
        selector: BELL,
        title: 'Notifications',
        content: 'You are told when an engineer submits a work order for review.',
        placement: 'bottom',
      },
    ],
  },
  manager: {
    label: 'Project manager',
    steps: [
      {
        id: 'welcome',
        title: 'Welcome to Axiom',
        content: 'You run your projects: sites and milestones, work orders for your engineers, QC approval, and the first approval on money requested for your projects.',
      },
      {
        id: 'decisions',
        selector: '#decisions',
        title: 'Needs your decision',
        content: 'Work orders waiting for QC approval and finance requests waiting for your approval, in one queue.',
        placement: 'top',
      },
      {
        id: 'projects',
        selector: nav('/projects'),
        title: 'Projects',
        content: 'Your projects with their sites, milestones and work orders.',
        placement: 'right',
      },
      {
        id: 'finance-queue',
        selector: nav('/finance/queue'),
        title: 'Finance queue',
        content: 'Advances and reimbursements raised on your projects that need your approval before they go to the director.',
        placement: 'right',
      },
      {
        id: 'users',
        selector: nav('/users'),
        title: 'Your team',
        content: 'Add field engineers and give them access to your projects so you can assign them work.',
        placement: 'right',
      },
    ],
  },
  director: {
    label: 'Project director',
    steps: [
      {
        id: 'welcome',
        title: 'Welcome to Axiom',
        content: 'You oversee your projects and give the second approval on money requested for them. Everything else is here for you to read.',
      },
      {
        id: 'finance-queue',
        selector: nav('/finance/queue'),
        title: 'Finance queue',
        content: 'Requests the project manager has approved and that now need yours before finance pays them.',
        placement: 'right',
      },
      {
        id: 'reports',
        selector: nav('/reports'),
        title: 'Portfolio report',
        content: 'Progress and spend across the projects you oversee, with a CSV download.',
        placement: 'right',
      },
      {
        id: 'projects',
        selector: nav('/projects'),
        title: 'Projects',
        content: 'Each project with its sites, milestones and work orders, to follow without changing anything.',
        placement: 'right',
      },
    ],
  },
  finance: {
    label: 'Finance',
    steps: [
      {
        id: 'welcome',
        title: 'Welcome to Axiom',
        content: 'You pay the requests that have been approved, record the cash people return from their advances, and keep the expense categories.',
      },
      {
        id: 'queue',
        selector: nav('/finance/queue'),
        title: 'Queue',
        content: 'Requests approved by the project manager and director, waiting for you to record the payment.',
        placement: 'right',
      },
      {
        id: 'history',
        selector: nav('/finance/history'),
        title: 'History',
        content: 'Every request that has been through finance, with its approvals and receipts.',
        placement: 'right',
      },
      {
        id: 'categories',
        selector: nav('/finance/categories'),
        title: 'Categories',
        content: 'The expense categories people choose from when they ask for money or settle an advance.',
        placement: 'right',
      },
      {
        id: 'reports',
        selector: nav('/finance/reports'),
        title: 'Spend report',
        content: 'Spend by project and category, month by month.',
        placement: 'right',
      },
    ],
  },
  admin: {
    label: 'Administrator',
    steps: [
      {
        id: 'welcome',
        title: 'Welcome to Axiom',
        content: 'You look after the platform: the people who use it, their roles and project access, and the record of what changed.',
      },
      {
        id: 'users',
        selector: nav('/users'),
        title: 'Users',
        content: 'Add people, give them a role, and choose which projects they can reach.',
        placement: 'right',
      },
      {
        id: 'projects',
        selector: '#projects',
        title: 'Projects',
        content: 'Every project in the organisation, with its progress. Start a new one from here.',
        placement: 'top',
      },
      {
        id: 'audit',
        selector: '#audit-log',
        title: 'Audit log',
        content: 'Each change anyone makes is recorded here and cannot be edited. Filter it by kind of change.',
        placement: 'top',
      },
    ],
  },
  viewer: {
    label: 'Viewer',
    steps: [
      {
        id: 'welcome',
        title: 'Welcome to Axiom',
        content: 'You can follow the projects that have been shared with you. Nothing here asks you to approve or change anything.',
      },
      {
        id: 'projects',
        selector: nav('/projects'),
        title: 'Projects',
        content: 'The projects shared with you, with their sites and milestones.',
        placement: 'right',
      },
      {
        id: 'status',
        selector: '#work-order-status',
        title: 'Work order status',
        content: 'How the work on those projects is going: done, in progress, waiting for QC, or overdue.',
        placement: 'top',
      },
    ],
  },
};

/** The tour for a home; anything unrecognised gets the read-only one, as it gets the read-only home. */
export function tourFor(home: string | undefined): RoleTour {
  return (home && ROLE_TOURS[home as HomeView]) || ROLE_TOURS.viewer;
}

/**
 * Bump when the tours change enough that everyone should see them again. The
 * key is per home, so someone whose role changes is shown the new role's tour.
 */
export const TOUR_VERSION = 3;
export const tourSeenKey = (home: string) => `ipms_product_tour_seen_${home}_v${TOUR_VERSION}`;
