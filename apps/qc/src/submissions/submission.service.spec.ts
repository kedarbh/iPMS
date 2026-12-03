import { describe, expect, it, vi, beforeEach } from 'vitest';
import { scopeWhere, type AuthzScope } from '@ipms/authz';
import { SubmissionService } from './submission.service.js';

describe('SubmissionService', () => {
  let service: SubmissionService;
  let prisma: any;
  let geofenceClient: any;
  let media: any;
  let kinds: Record<string, 'PHOTO' | 'VIDEO'> = {};

  beforeEach(() => {
    vi.clearAllMocks();
    kinds = {};

    prisma = {
      submission: {
        findUnique: vi.fn(),
        findFirst: vi.fn(),
        findMany: vi.fn().mockResolvedValue([]),
        aggregate: vi.fn().mockResolvedValue({ _max: { attemptNo: 1 } }),
        create: vi.fn(),
        update: vi.fn(),
      },
      workOrder: {
        findUnique: vi.fn(),
        update: vi.fn(),
        updateMany: vi.fn().mockResolvedValue({ count: 1 }),
      },
      templateVersion: {
        findUnique: vi.fn(),
      },
      checklistItem: {
        findMany: vi.fn().mockResolvedValue([]),
        count: vi.fn().mockResolvedValue(0),
      },
      itemResponse: {
        create: vi.fn(),
        update: vi.fn(),
      },
      itemMedia: {
        createMany: vi.fn(),
      },
      workOrderDraft: { findUnique: vi.fn().mockResolvedValue(null), deleteMany: vi.fn() },
      outboxEvent: {
        create: vi.fn(),
      },
      auditEvent: {
        create: vi.fn(),
      },
      workOrderEvent: {
        create: vi.fn(),
      },
      reviewDecision: {
        create: vi.fn(),
      },
      $queryRaw: vi.fn().mockResolvedValue([]),
      $transaction: vi.fn(async (cb) => cb(prisma)),
    };

    geofenceClient = {
      fetch: vi.fn().mockResolvedValue(null),
    };

    media = {
      check: vi.fn(async (body: { mediaIds: string[] }) => body.mediaIds.map((id) => ({ id, kind: kinds[id] ?? 'PHOTO', usable: true }))),
      attach: vi.fn().mockResolvedValue('attached'),
    };
    service = new SubmissionService(prisma, geofenceClient, media, 7);
  });

  describe('createSubmission validation', () => {
    const actorId = '0192f7a0-0000-7000-8000-000000000001';
    const taskId = '0192f7a0-0000-7000-8000-000000000002';
    const projectId = '0192f7a0-0000-7000-8000-000000000003';
    const siteId = '0192f7a0-0000-7000-8000-000000000004';
    const templateId = '0192f7a0-0000-7000-8000-000000000005';
    const templateVersionId = '0192f7a0-0000-7000-8000-000000000006';
    const itemId = '0192f7a0-0000-7000-8000-000000000007';

    beforeEach(() => {
      prisma.submission.findUnique.mockResolvedValue(null); // not duplicate
      prisma.submission.findFirst.mockResolvedValue(null); // no pending

      prisma.workOrder.findUnique.mockResolvedValue({
        id: taskId,
        assigneeId: actorId,
        status: 'ONGOING',
        projectId,
        siteId,
        templateId,
      });

      prisma.templateVersion.findUnique.mockResolvedValue({
        id: templateVersionId,
        templateId,
        version: 1,
        status: 'PUBLISHED',
        publishedAt: new Date(),
        template: { status: 'ACTIVE' },
        sections: [
          {
            id: 'sec-1',
            items: [
              {
                id: itemId,
                number: '1.1',
                isRequired: true,
                allowsNa: false,
                minPhotos: 1,
                maxPhotos: 5,
                minVideos: 0,
                maxVideos: 1,
              },
            ],
          },
        ],
      });
    });

    const P = (n: number) => `0192f7a0-0000-7000-8000-0000000000${String(n).padStart(2, '0')}`;
    const dtoWith = (mediaIds: string[], extra: Record<string, unknown> = {}) => ({
      taskId, siteId, projectId, templateVersionId, idempotencyKey: `idem-${Math.random()}`,
      responses: [{ itemId, selfCheckResult: 'PASS' as const, mediaIds }], ...extra,
    });

    it('counts photos and videos by the kinds media reports', async () => {
      kinds = { [P(2)]: 'VIDEO' };
      prisma.submission.create.mockResolvedValue({ id: 'sub-1', attemptNo: 2, submittedAt: new Date() });
      prisma.itemResponse.create.mockResolvedValue({ id: 'resp-1' });
      await service.createSubmission(dtoWith([P(1), P(2)]) as any, actorId, 'Bearer t');
      expect(media.check).toHaveBeenCalledWith({ workOrderId: taskId, siteId, mediaIds: [P(1), P(2)] }, 'Bearer t');
      expect(prisma.itemMedia.createMany).toHaveBeenCalledWith({ data: [
        { id: expect.any(String), itemResponseId: 'resp-1', mediaId: P(1), kind: 'PHOTO', sequence: 0 },
        { id: expect.any(String), itemResponseId: 'resp-1', mediaId: P(2), kind: 'VIDEO', sequence: 1 },
      ] });
      const submissionId = prisma.submission.create.mock.calls[0][0].data.id;
      expect(media.attach).toHaveBeenCalledWith({ submissionId, workOrderId: taskId, siteId, mediaIds: [P(1), P(2)] }, 'Bearer t');
      expect(prisma.workOrderDraft.deleteMany).toHaveBeenCalledWith({ where: { workOrderId: taskId } });
    });

    it('publishes the work order and site labels the notification service needs', async () => {
      prisma.workOrder.findUnique.mockResolvedValue({
        id: taskId, assigneeId: actorId, status: 'ONGOING', projectId, siteId, templateId,
        title: 'Tower foundation check', siteCode: 'KOS121',
      });
      prisma.submission.create.mockResolvedValue({
        id: 'sub-1', taskId, projectId, siteId, attemptNo: 2, submittedAt: new Date('2026-10-02T08:00:00Z'),
      });
      prisma.itemResponse.create.mockResolvedValue({ id: 'resp-1' });
      await service.createSubmission(dtoWith([P(1)]) as any, actorId, 'Bearer t');
      const record = prisma.outboxEvent.create.mock.calls[0][0].data;
      expect(record.subject).toBe('qc.submission.submitted');
      expect(record.payload).toMatchObject({
        submissionId: 'sub-1', workOrderId: taskId, workOrderTitle: 'Tower foundation check',
        siteId, siteCode: 'KOS121', projectId, submittedBy: actorId, attemptNo: 2,
      });
    });

    it('refuses too few photos without attaching anything', async () => {
      kinds = { [P(1)]: 'VIDEO' };
      await expect(service.createSubmission(dtoWith([P(1)]) as any, actorId, 'b')).rejects.toThrow('Item 1.1 needs 1–5 photos; it has 0');
      expect(media.attach).not.toHaveBeenCalled();
    });

    it('refuses too many videos', async () => {
      kinds = { [P(2)]: 'VIDEO', [P(3)]: 'VIDEO' };
      await expect(service.createSubmission(dtoWith([P(1), P(2), P(3)]) as any, actorId, 'b')).rejects.toThrow('Item 1.1 allows at most 1 video; it has 2');
    });

    it('refuses the same file twice', async () => {
      await expect(service.createSubmission(dtoWith([P(1), P(1)]) as any, actorId, 'b')).rejects.toThrow('Item 1.1 lists the same file twice');
    });

    it('refuses with MEDIA_NOT_READY and each file’s reason', async () => {
      media.check.mockResolvedValue([{ id: P(1), kind: 'PHOTO', usable: false, reason: 'UPLOADING' }]);
      await expect(service.createSubmission(dtoWith([P(1)]) as any, actorId, 'b')).rejects.toMatchObject({
        status: 409, response: { details: { reason: 'MEDIA_NOT_READY', files: [{ id: P(1), reason: 'UPLOADING' }] } },
      });
      expect(media.attach).not.toHaveBeenCalled();
    });

    it('re-checks and refuses when attach loses a race', async () => {
      media.attach.mockResolvedValue('refused');
      media.check
        .mockResolvedValueOnce([{ id: P(1), kind: 'PHOTO', usable: true }])
        .mockResolvedValueOnce([{ id: P(1), kind: 'PHOTO', usable: false, reason: 'NOT_FOUND' }]);
      await expect(service.createSubmission(dtoWith([P(1)]) as any, actorId, 'b')).rejects.toMatchObject({
        status: 409, response: { details: { reason: 'MEDIA_NOT_READY', files: [{ id: P(1), reason: 'NOT_FOUND' }] } },
      });
      expect(prisma.submission.create).not.toHaveBeenCalled();
    });

    it('refuses while the draft is held by another device', async () => {
      prisma.workOrderDraft.findUnique.mockResolvedValue({ deviceId: 'other', deviceLabel: 'Pixel 7', updatedAt: new Date('2026-09-30T08:00:00Z') });
      await expect(service.createSubmission(dtoWith([P(1)], { deviceId: 'mine' }) as any, actorId, 'b')).rejects.toMatchObject({
        status: 409, response: { details: { reason: 'DRAFT_HELD_ELSEWHERE', deviceLabel: 'Pixel 7' } },
      });
    });

    it('refuses more than 1500 files in one submission before asking media', async () => {
      const ids = Array.from({ length: 1501 }, (_, n) => `0192f7a0-0000-7000-8000-${String(n).padStart(12, '0')}`);
      await expect(service.createSubmission(dtoWith(ids) as any, actorId, 'b')).rejects.toMatchObject({ status: 400, message: 'A submission can carry at most 1500 files' });
      expect(media.check).not.toHaveBeenCalled();
    });

    it.each([
      ['a file is missing from the answer', [{ id: P(1), kind: 'PHOTO', usable: true }]],
      ['a file is answered twice', [{ id: P(1), kind: 'PHOTO', usable: true }, { id: P(1), kind: 'PHOTO', usable: true }, { id: P(2), kind: 'PHOTO', usable: true }]],
      ['an unknown file is answered', [{ id: P(1), kind: 'PHOTO', usable: true }, { id: P(3), kind: 'PHOTO', usable: true }]],
      ['a usable file has no kind', [{ id: P(1), kind: 'PHOTO', usable: true }, { id: P(2), kind: null, usable: true }]],
    ])('answers 503 when media’s answer is inconsistent: %s', async (_label, answer) => {
      media.check.mockResolvedValue(answer);
      await expect(service.createSubmission(dtoWith([P(1), P(2)]) as any, actorId, 'b')).rejects.toMatchObject({
        status: 503, message: 'Evidence could not be checked right now. Try again shortly.',
      });
      expect(media.attach).not.toHaveBeenCalled();
    });

    it('re-checks the assignee, status and draft holder under the work-order lock', async () => {
      // Pre-check sees a free work order; inside the transaction another device holds the draft.
      prisma.workOrderDraft.findUnique.mockResolvedValueOnce(null).mockResolvedValueOnce({ deviceId: 'other', deviceLabel: 'Pixel 7', updatedAt: new Date() });
      await expect(service.createSubmission(dtoWith([P(1)]) as any, actorId, 'b')).rejects.toMatchObject({ status: 409, response: { details: { reason: 'DRAFT_HELD_ELSEWHERE' } } });
      expect(prisma.$queryRaw).toHaveBeenCalledTimes(1);
      expect(prisma.submission.create).not.toHaveBeenCalled();
    });

    it('asks for no photos on an item marked N/A', async () => {
      const version = await prisma.templateVersion.findUnique();
      prisma.templateVersion.findUnique.mockResolvedValue({
        ...version,
        sections: [{ id: 'sec-1', items: [{ ...version.sections[0].items[0], allowsNa: true }] }],
      });
      prisma.submission.create.mockResolvedValue({ id: 'sub-1', attemptNo: 1, submittedAt: new Date() });
      prisma.itemResponse.create.mockResolvedValue({ id: 'resp-1' });
      const dto = { ...dtoWith([]), responses: [{ itemId, selfCheckResult: 'NA' as const, mediaIds: [] }] };
      await expect(service.createSubmission(dto as any, actorId, 'b')).resolves.toBeDefined();
    });

    it('still refuses N/A where it is not allowed', async () => {
      const dto = { ...dtoWith([P(1)]), responses: [{ itemId, selfCheckResult: 'NA' as const, mediaIds: [P(1)] }] };
      await expect(service.createSubmission(dto as any, actorId, 'b')).rejects.toThrow('Item 1.1 does not allow N/A');
    });

    describe('partial submission', () => {
      const other = '0192f7a0-0000-7000-8000-000000000008';
      beforeEach(() => {
        const version = { id: templateVersionId, templateId, version: 1, status: 'PUBLISHED', template: { disabledAt: null }, sections: [{ id: 'sec-1', items: [
          { id: itemId, number: '1.1', isRequired: true, allowsNa: false, allowsPartial: true, minPhotos: 1, maxPhotos: 5, minVideos: 0, maxVideos: 1 },
          { id: other, number: '1.2', isRequired: true, allowsNa: false, minPhotos: 0, maxPhotos: 5, minVideos: 0, maxVideos: 0 },
        ] }] };
        prisma.templateVersion.findUnique.mockResolvedValue(version);
        prisma.submission.create.mockResolvedValue({ id: 'sub-1', taskId, projectId, siteId, attemptNo: 1, submittedAt: new Date() });
        prisma.itemResponse.create.mockResolvedValue({ id: 'resp-1' });
      });

      it('refuses a full submission that leaves out a required item', async () => {
        await expect(service.createSubmission(dtoWith([P(1)]) as any, actorId, 'b')).rejects.toThrow('every required item');
      });

      it('accepts only the finished items when marked partial, and records it', async () => {
        await service.createSubmission(dtoWith([P(1)], { partial: true }) as any, actorId, 'b');
        expect(prisma.submission.create.mock.calls[0][0].data).toMatchObject({ isPartial: true, status: 'SUBMITTED' });
        expect(prisma.outboxEvent.create.mock.calls[0][0].data.payload).toMatchObject({ partial: true });
        expect(prisma.workOrder.update).toHaveBeenCalledWith(expect.objectContaining({ data: expect.objectContaining({ status: 'REVIEWING' }) }));
      });

      it('refuses an item the checklist does not allow to go ahead of the rest', async () => {
        const dto = { ...dtoWith([], { partial: true }), responses: [{ itemId: other, selfCheckResult: 'PASS' as const, mediaIds: [] }] };
        await expect(service.createSubmission(dto as any, actorId, 'b')).rejects.toThrow('Item 1.2 cannot be submitted partially');
      });

      it('does not ask again for items QC already approved, and refuses them if sent', async () => {
        prisma.submission.findMany.mockResolvedValue([{ templateVersionId, templateVersion: 1, responses: [{ itemId }] }]);
        const rest = { ...dtoWith([]), responses: [{ itemId: other, selfCheckResult: 'PASS' as const, mediaIds: [] }] };
        await expect(service.createSubmission(rest as any, actorId, 'b')).resolves.toBeDefined();
        expect(prisma.submission.create.mock.calls[0][0].data).toMatchObject({ isPartial: false });
        const both = { ...rest, idempotencyKey: 'idem-both', responses: [...rest.responses, { itemId, selfCheckResult: 'PASS' as const, mediaIds: [P(1)] }] };
        await expect(service.createSubmission(both as any, actorId, 'b')).rejects.toThrow('Item 1.1 was already approved by QC');
      });

      it('keeps the rest on the version the approved part was made on', async () => {
        prisma.submission.findMany.mockResolvedValue([{ templateVersionId: 'older-version', templateVersion: 1, responses: [{ itemId }] }]);
        await expect(service.createSubmission(dtoWith([P(1)], { partial: true }) as any, actorId, 'b')).rejects.toThrow('approved on version 1');
      });

      it('refuses a completed work order', async () => {
        prisma.workOrder.findUnique.mockResolvedValue({ id: taskId, assigneeId: actorId, status: 'COMPLETED', projectId, siteId, templateId });
        await expect(service.createSubmission(dtoWith([P(1)], { partial: true }) as any, actorId, 'b')).rejects.toThrow('already been approved');
      });
    });
  });

  describe('reviewSubmission', () => {
    const actorId = '0192f7a0-0000-7000-8000-000000000001';
    const submissionId = '0192f7a0-0000-7000-8000-000000000002';
    const itemId = '0192f7a0-0000-7000-8000-000000000003';
    const taskId = '0192f7a0-0000-7000-8000-000000000004';
    const projectId = '0192f7a0-0000-7000-8000-000000000005';
    const submitter = '0192f7a0-0000-7000-8000-000000000006';
    const siteId = '0192f7a0-0000-7000-8000-000000000007';
    const scope: AuthzScope = { global: false, projectIds: [projectId], siteIds: [] };

    beforeEach(() => {
      prisma.submission.findFirst.mockResolvedValue({
        id: submissionId,
        status: 'SUBMITTED',
        taskId,
        projectId,
        attemptNo: 1,
        responses: [
          {
            id: 'resp-1',
            itemId,
            item: { id: itemId, number: '1.1' },
          },
        ],
      });
      prisma.submission.update.mockResolvedValue({
        id: submissionId,
        status: 'APPROVED',
        taskId,
        projectId,
        attemptNo: 1,
        reviewedAt: new Date(),
      });
      prisma.workOrder.findUnique.mockResolvedValue({ id: taskId });
    });

    describe('of a partial submission', () => {
      const other = '0192f7a0-0000-7000-8000-000000000009';
      const approve = { decision: 'APPROVE' as const, itemReviews: [{ itemId, result: 'APPROVED' as const }] };
      beforeEach(() => {
        prisma.submission.findFirst.mockResolvedValue({
          id: submissionId, status: 'SUBMITTED', taskId, projectId, attemptNo: 2, isPartial: true, templateVersionId: 'v-1',
          responses: [{ id: 'resp-1', itemId, item: { id: itemId, number: '1.1' } }],
        });
        prisma.checklistItem.findMany.mockResolvedValue([{ id: itemId }, { id: other }]);
      });

      it('keeps the work order open for the rest when approved', async () => {
        await service.reviewSubmission(submissionId, approve, actorId, scope);
        expect(prisma.submission.update).toHaveBeenCalledWith(expect.objectContaining({ data: expect.objectContaining({ status: 'APPROVED' }) }));
        expect(prisma.workOrder.updateMany).toHaveBeenCalledWith(expect.objectContaining({ data: expect.objectContaining({ status: 'ONGOING', actualCompletionAt: null }) }));
        expect(prisma.outboxEvent.create.mock.calls[0][0].data.payload).toMatchObject({ decision: 'APPROVE', partial: true });
      });

      it('completes the work order when it brings the last required items', async () => {
        prisma.submission.findMany.mockResolvedValue([{ templateVersionId: 'v-1', templateVersion: 1, responses: [{ itemId: other }] }]);
        await service.reviewSubmission(submissionId, approve, actorId, scope);
        expect(prisma.workOrder.updateMany).toHaveBeenCalledWith(expect.objectContaining({ data: expect.objectContaining({ status: 'COMPLETED' }) }));
        expect(prisma.outboxEvent.create.mock.calls[0][0].data.payload.partial).toBeUndefined();
      });

      it('sends it back for rework like any other', async () => {
        await service.reviewSubmission(submissionId, { decision: 'REJECT_REWORK', comment: 'Blurred', itemReviews: [{ itemId, result: 'REJECTED' }] } as any, actorId, scope);
        expect(prisma.workOrder.updateMany).toHaveBeenCalledWith(expect.objectContaining({ data: expect.objectContaining({ status: 'RECTIFYING' }) }));
      });
    });

    it('looks the submission up within the caller’s scope', async () => {
      const dto = { decision: 'APPROVE' as const, itemReviews: [{ itemId, result: 'APPROVED' as const }] };
      await service.reviewSubmission(submissionId, dto, actorId, scope);
      expect(prisma.submission.findFirst).toHaveBeenCalledWith(expect.objectContaining({
        where: { AND: [{ id: submissionId }, scopeWhere(scope)] },
      }));
    });

    it('publishes who submitted the work and the labels the notification service needs', async () => {
      prisma.submission.update.mockResolvedValue({
        id: submissionId, status: 'REJECTED_REWORK', taskId, projectId, siteId, attemptNo: 2,
        submittedBy: submitter, reviewedAt: new Date('2026-10-02T09:00:00Z'),
      });
      prisma.workOrder.findUnique.mockResolvedValue({ id: taskId, title: 'Tower foundation check', siteCode: 'KOS121' });
      const dto = { decision: 'REJECT_REWORK' as const, comment: 'Photo is blurred', itemReviews: [{ itemId, result: 'REJECTED' as const }] };
      await service.reviewSubmission(submissionId, dto as any, actorId, scope);
      const record = prisma.outboxEvent.create.mock.calls[0][0].data;
      expect(record.subject).toBe('qc.submission.reviewed');
      expect(record.payload).toMatchObject({
        submissionId, workOrderId: taskId, workOrderTitle: 'Tower foundation check', siteId, siteCode: 'KOS121',
        submittedBy: submitter, decision: 'REJECT_REWORK', reviewedBy: actorId, comment: 'Photo is blurred',
      });
    });

    it('answers 404 for a submission outside the caller’s scope, before writing anything', async () => {
      prisma.submission.findFirst.mockResolvedValue(null);
      const dto = { decision: 'APPROVE' as const, itemReviews: [{ itemId, result: 'APPROVED' as const }] };
      await expect(service.reviewSubmission(submissionId, dto, actorId, { global: false, projectIds: [], siteIds: [] }))
        .rejects.toMatchObject({ status: 404 });
      expect(prisma.$transaction).not.toHaveBeenCalled();
      expect(prisma.itemResponse.update).not.toHaveBeenCalled();
      expect(prisma.reviewDecision.create).not.toHaveBeenCalled();
      expect(prisma.submission.update).not.toHaveBeenCalled();
      expect(prisma.workOrder.updateMany).not.toHaveBeenCalled();
      expect(prisma.outboxEvent.create).not.toHaveBeenCalled();
    });

    it('rejects approval when an item review is REJECTED', async () => {
      const dto = {
        decision: 'APPROVE' as const,
        itemReviews: [
          {
            itemId,
            result: 'REJECTED' as const,
            description: 'Photo blur',
          },
        ],
      };

      await expect(service.reviewSubmission(submissionId, dto as any, actorId, scope)).rejects.toThrow(
        'A submission with rejected items cannot be approved',
      );
    });

    it('successfully approves submission and completes work order when all items pass', async () => {
      const dto = {
        decision: 'APPROVE' as const,
        comment: 'All tests verified',
        itemReviews: [
          {
            itemId,
            result: 'APPROVED' as const,
          },
        ],
      };

      await service.reviewSubmission(submissionId, dto as any, actorId, scope);
      expect(prisma.reviewDecision.create).toHaveBeenCalledWith(
        expect.objectContaining({
          data: expect.objectContaining({ decision: 'APPROVE' }),
        }),
      );
      expect(prisma.workOrder.updateMany).toHaveBeenCalledWith(
        expect.objectContaining({
          data: expect.objectContaining({ status: 'COMPLETED' }),
        }),
      );
    });

    it('successfully rejects submission and sets work order to RECTIFYING when decision is REJECT', async () => {
      const dto = {
        decision: 'REJECT' as const,
        comment: 'Rework needed',
        itemReviews: [
          {
            itemId,
            result: 'REJECTED' as const,
            description: 'Insufficient photo evidence',
          },
        ],
      };

      prisma.submission.update.mockResolvedValue({
        id: submissionId,
        status: 'REJECTED_REWORK',
        taskId,
        projectId,
        attemptNo: 1,
        reviewedAt: new Date(),
      });

      await service.reviewSubmission(submissionId, dto as any, actorId, scope);
      expect(prisma.workOrder.updateMany).toHaveBeenCalledWith(
        expect.objectContaining({
          data: expect.objectContaining({ status: 'RECTIFYING' }),
        }),
      );
    });
  });
});
