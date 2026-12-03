import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import '../../../core/config/env.dart';
import '../../../core/network/api_exceptions.dart';
import '../../../core/services/background_watermark_service.dart';
import '../../../core/services/geofence_service.dart';
import '../../../core/storage/checklist_marks_store.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';
import '../../auth/providers/auth_provider.dart';
import '../../map/presentation/site_map_screen.dart';
import '../../media/providers/evidence_sync_provider.dart';
import '../../media/providers/evidence_upload_provider.dart';
import 'continuous_camera_screen.dart';
import '../data/demo_checklists.dart';
import '../data/task_repository.dart';
import '../domain/models/checklist_item.dart';
import '../domain/models/task_evidence.dart';
import '../domain/models/task_item.dart';
import '../providers/evidence_provider.dart';
import '../providers/task_providers.dart';
import 'widgets/photo_preview_modal.dart';
import 'widgets/session_photo_browser_modal.dart';

class TaskDetailScreen extends ConsumerStatefulWidget {
  const TaskDetailScreen({super.key, required this.task});

  final TaskItem task;

  @override
  ConsumerState<TaskDetailScreen> createState() => _TaskDetailScreenState();
}

class _TaskDetailScreenState extends ConsumerState<TaskDetailScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _isSubmitting = false;
  bool _isUploading = false;

  /// Set from a successful submit until the work order is re-read, so the
  /// screen locks at once instead of waiting for the new status.
  bool _justSubmitted = false;
  List<ChecklistItem> _checklist = [];

  /// The published checklist from qc; null in demo mode or until loaded.
  TaskChecklist? _serverChecklist;
  bool _loadingChecklist = false;
  String? _checklistError;

  /// The reviewer's feedback, when the work order was sent back for rework.
  ReviewFeedback? _review;

  /// Kept across retries of one submission so a resend after a dropped
  /// response cannot create a second attempt; cleared once it succeeds.
  String? _submissionKey;
  StreamSubscription<TaskEvidence>? _watermarkSub;
  final ChecklistMarksStore _marksStore = ChecklistMarksStore();

  /// The remark typed on each item, by item id, with the field that edits it.
  final Map<String, String> _remarks = {};
  final Map<String, TextEditingController> _remarkControllers = {};
  Timer? _saveDebounce;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    if (AppConfig.demoMode) {
      _checklist = DemoChecklists.forTask(widget.task);
    } else {
      _loadChecklist();
    }

    // Reactively receive completed background watermark jobs
    _watermarkSub = BackgroundWatermarkService.onWatermarkCompleted.listen((
      evidence,
    ) {
      // The evidence notifier records the photo (even if this screen has
      // closed); here only the checklist display follows.
      if (evidence.taskId == widget.task.id && mounted) {
        if (evidence.checklistItemId != null) {
          // The evidence notifier files the photo in this same event; send it
          // once that has happened.
          scheduleMicrotask(() {
            if (mounted) {
              unawaited(
                ref
                    .read(evidenceUploaderProvider)
                    .upload(evidence.taskId, evidence.id),
              );
            }
          });
          final idx = _checklist.indexWhere(
            (c) => c.id == evidence.checklistItemId,
          );
          if (idx != -1 && !_checklist[idx].isCompleted) {
            setState(() {
              _checklist[idx] = _checklist[idx].copyWith(
                isCompleted: true,
                verdict: 'PASS',
              );
            });
          }
        }
      }
    });
  }

  @override
  void dispose() {
    _watermarkSub?.cancel();
    _saveDebounce?.cancel();
    for (final c in _remarkControllers.values) {
      c.dispose();
    }
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadChecklist() async {
    setState(() {
      _loadingChecklist = true;
      _checklistError = null;
    });
    try {
      final checklist = await ref
          .read(taskRepositoryProvider)
          .getChecklist(widget.task.id);
      // Photos saved from an earlier session count towards their items.
      await ref.read(taskEvidenceProvider.notifier).restored;
      if (!mounted) return;

      // The work order as the server has it now: the list this screen was
      // opened from can be stale, and a submission made on another phone is
      // only known from here.
      var task = widget.task;
      try {
        task = await ref.read(taskDetailProvider(widget.task.id).future);
      } catch (_) {}
      final submission = await _loadSubmission(task);
      if (!mounted) return;

      // N/A marks and remarks: this phone's own if it has any for this work
      // order, otherwise what the last submission says (a rework picked up on
      // a different phone).
      final owner = ref.read(sessionOwnerProvider);
      var local = owner == null
          ? null
          : await _marksStore.load(owner, widget.task.id);
      if (!mounted) return;
      // A submission made after this phone last touched them (from here or
      // another phone) is the newer record.
      final submittedAt = submission?.submittedAt;
      if (local != null &&
          submittedAt != null &&
          !local.savedAt.isAfter(submittedAt)) {
        local = null;
      }
      final naIds =
          local?.na ??
          {
            for (final e
                in (submission?.answers ?? const <String, SubmittedAnswer>{})
                    .entries)
              if (e.value.isNa) e.key,
          };
      final remarks =
          local?.remarks ??
          {
            for (final e
                in (submission?.answers ?? const <String, SubmittedAnswer>{})
                    .entries)
              if ((e.value.remark ?? '').isNotEmpty) e.key: e.value.remark!,
          };

      final evidence = ref.read(taskEvidenceListProvider(widget.task.id));
      setState(() {
        _serverChecklist = checklist;
        _review = submission;
        _remarks
          ..clear()
          ..addAll(remarks);
        for (final entry in remarks.entries) {
          _remarkController(entry.key).text = entry.value;
        }
        _checklist = checklist.items.map((item) {
          // Approved by QC in an earlier partial submission: done and locked.
          if (checklist.approvedItemIds.contains(item.id)) {
            return item.copyWith(isApproved: true, isCompleted: true, verdict: 'PASS');
          }
          if (naIds.contains(item.id) && item.allowsNa) {
            return item.copyWith(isCompleted: true, verdict: 'NA');
          }
          final hasPhotos = evidence.any((e) => e.checklistItemId == item.id);
          return hasPhotos
              ? item.copyWith(isCompleted: true, verdict: 'PASS')
              : item;
        }).toList();
        _loadingChecklist = false;
      });
      // Pick up where an earlier session stopped: send what has not gone
      // yet, and ask about what the server was still checking.
      final uploader = ref.read(evidenceUploaderProvider);
      unawaited(uploader.uploadPending(widget.task.id));
      unawaited(uploader.refreshStatuses(widget.task.id).catchError((_) {}));
      unawaited(_pullRemotePhotos(task, checklist));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _checklistError = e.toString();
        _loadingChecklist = false;
      });
    }
  }

  /// The work order's latest submission, which holds the answers and the
  /// reviewer's feedback; null when there is none or it cannot be read.
  Future<ReviewFeedback?> _loadSubmission(TaskItem task) async {
    final submissionId = task.currentSubmissionId;
    if (submissionId == null) return null;
    try {
      return await ref
          .read(taskRepositoryProvider)
          .getReviewFeedback(submissionId);
    } catch (_) {
      // The checklist is still usable without the reviewer's notes.
      return null;
    }
  }

  /// Photos taken or uploaded on another phone arrive here, so the work can be
  /// carried on from any device.
  Future<void> _pullRemotePhotos(TaskItem task, TaskChecklist checklist) async {
    try {
      final titles = {
        for (final i in checklist.items) i.id: '${i.itemNumber} ${i.title}',
      };
      final gained = await ref.read(evidenceSyncProvider).pull(task, titles);
      if (!mounted || gained.isEmpty) return;
      setState(() {
        for (var i = 0; i < _checklist.length; i++) {
          final item = _checklist[i];
          if (gained.contains(item.id) &&
              item.verdict != 'NA' &&
              !item.isCompleted) {
            _checklist[i] = item.copyWith(isCompleted: true, verdict: 'PASS');
          }
        }
      });
    } catch (_) {
      // Offline or the media service is down: this phone's own photos still
      // work, and the next visit tries again.
    }
  }

  TextEditingController _remarkController(String itemId) =>
      _remarkControllers.putIfAbsent(itemId, () => TextEditingController());

  void _onRemarkChanged(String itemId, String text) {
    final value = text.trim();
    if (value.isEmpty) {
      _remarks.remove(itemId);
    } else {
      _remarks[itemId] = text;
    }
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 600), _saveMarks);
  }

  /// Evidence can be added or removed only while the work order is waiting on
  /// the assignee: not yet submitted, or sent back for rework. Under review,
  /// completed or cancelled it is view-only.
  bool _canWork(TaskItem task) =>
      AppConfig.demoMode || (task.isSubmittable && !_justSubmitted);

  void _showMessage(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: isError
            ? AppColors.statusBlockedText
            : AppColors.darkSlate,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        content: Text(
          message,
          style: const TextStyle(fontSize: 12, color: Colors.white),
        ),
      ),
    );
  }

  /// Opens the continuous camera for [item]: photos keep being taken until
  /// the engineer taps Done.
  Future<void> _capturePhotoForItem(TaskItem task, ChecklistItem item) async {
    if (!_canWork(task)) {
      _showMessage(
        'This work order cannot be changed right now.',
        isError: true,
      );
      return;
    }
    if (item.isApproved) {
      _showMessage('${item.itemNumber} is already approved by QC.');
      return;
    }
    if (!item.acceptsPhotos) {
      _showMessage('${item.itemNumber} does not take photos.');
      return;
    }
    final taken = await Navigator.push<int>(
      context,
      MaterialPageRoute<int>(
        fullscreenDialog: true,
        builder: (_) => ContinuousCameraScreen(task: task, item: item),
      ),
    );
    if (!mounted || taken == null || taken == 0) return;
    setState(() {
      final idx = _checklist.indexWhere((c) => c.id == item.id);
      if (idx != -1) {
        _checklist[idx] = _checklist[idx].copyWith(
          isCompleted: true,
          verdict: 'PASS',
        );
      }
    });
    _showMessage(
      '$taken photo${taken == 1 ? '' : 's'} added to ${item.itemNumber}. Watermarking and uploading.',
    );
  }

  void _toggleItemNA(TaskItem task, int index) {
    final item = _checklist[index];
    if (!_canWork(task) || item.isApproved) return;
    if (!item.allowsNa && item.verdict != 'NA') {
      _showMessage('${item.itemNumber} cannot be marked N/A.');
      return;
    }
    setState(() {
      if (item.verdict == 'NA') {
        final itemEvidence = ref
            .read(taskEvidenceListProvider(widget.task.id))
            .where((e) => e.checklistItemId == item.id)
            .toList();
        _checklist[index] = item.copyWith(
          verdict: itemEvidence.isNotEmpty ? 'PASS' : 'PENDING',
          isCompleted: itemEvidence.isNotEmpty,
        );
      } else {
        _checklist[index] = item.copyWith(verdict: 'NA', isCompleted: true);
      }
    });
    _saveMarks();
  }

  /// Keeps this phone's N/A marks and remarks, so they are still there when
  /// the task is reopened.
  void _saveMarks() {
    final owner = ref.read(sessionOwnerProvider);
    if (owner == null) return;
    unawaited(
      _marksStore.save(
        owner,
        widget.task.id,
        ChecklistMarks(
          na: {
            for (final i in _checklist)
              if (i.verdict == 'NA') i.id,
          },
          remarks: Map.of(_remarks),
        ),
      ),
    );
  }

  void _openSessionPhotoBrowser(TaskItem task, ChecklistItem item) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SessionPhotoBrowserModal(
        task: task,
        item: item,
        onPhotosAttached: (attached) {
          unawaited(ref.read(evidenceUploaderProvider).uploadPending(task.id));
          setState(() {
            final idx = _checklist.indexWhere((c) => c.id == item.id);
            if (idx != -1) {
              _checklist[idx] = _checklist[idx].copyWith(
                isCompleted: true,
                verdict: 'PASS',
              );
            }
          });
        },
        onCaptureNewRequested: () {
          _capturePhotoForItem(task, item);
        },
      ),
    );
  }

  /// Photos on checklist items that have not reached the media bucket yet.
  List<TaskEvidence> _unsent(List<TaskEvidence> evidence) => evidence
      .where(
        (e) =>
            !e.isSubmitted &&
            e.checklistItemId != null &&
            e.checklistItemId!.isNotEmpty &&
            !e.isUploaded,
      )
      .toList();

  /// Sends every photo to the bucket now, without submitting. Another user
  /// picking the work order up finds them already uploaded.
  Future<void> _uploadPhotos(TaskItem task, List<TaskEvidence> evidence) async {
    if (_isUploading || _isSubmitting) return;
    final unsent = _unsent(evidence);
    final inTray = evidence
        .where(
          (e) =>
              !e.isSubmitted &&
              (e.checklistItemId == null || e.checklistItemId!.isEmpty),
        )
        .length;
    final trayNote = inTray > 0
        ? ' $inTray photo${inTray == 1 ? ' is' : 's are'} not on a checklist item and can not be uploaded until attached.'
        : '';
    if (unsent.isEmpty) {
      _showMessage(
        'Everything on checklist items is already uploaded.$trayNote',
      );
      return;
    }
    setState(() => _isUploading = true);
    try {
      final notReady = await ref
          .read(evidenceUploaderProvider)
          .uploadAndWait(task.id, unsent.map((e) => e.id).toSet());
      if (notReady.isEmpty) {
        _showMessage(
          '${unsent.length} photo${unsent.length == 1 ? '' : 's'} uploaded.$trayNote',
        );
      } else {
        final firstError = notReady
            .map((e) => e.uploadError)
            .whereType<String>()
            .firstOrNull;
        _showMessage(
          '${unsent.length - notReady.length} of ${unsent.length} uploaded. ${notReady.length} did not go: ${firstError ?? 'still being checked, try again shortly.'}',
          isError: true,
        );
      }
    } catch (e) {
      _showMessage('Upload failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  /// Items that can go to QC now in a partial submission: allowed by the
  /// checklist, not yet approved, and finished (N/A, or with enough photos).
  List<ChecklistItem> _readyForPartial(List<TaskEvidence> evidenceList) =>
      _checklist.where((item) {
        if (!item.allowsPartial || item.isApproved) return false;
        if (item.verdict == 'NA') return true;
        final photos =
            evidenceList.where((e) => e.checklistItemId == item.id).length;
        return item.verdict == 'PASS' && photos >= item.minPhotos;
      }).toList();

  /// Sends the checklist for QC review. With [only], a partial submission of
  /// just those items; the rest of the checklist stays open.
  Future<void> _submitChecklistToQC(
    TaskItem task,
    List<TaskEvidence> evidenceList, {
    Set<String>? only,
  }) async {
    if (_isSubmitting) return;
    final missingItems = only != null ? <ChecklistItem>[] : _checklist.where((item) {
      if (item.verdict == 'NA' || item.isApproved) return false;
      final photos = evidenceList
          .where((e) => e.checklistItemId == item.id)
          .length;
      return photos < item.minPhotos;
    }).toList();

    if (missingItems.isNotEmpty) {
      _showIncompleteSubmissionSheet(task, missingItems, evidenceList);
      return;
    }

    if (AppConfig.demoMode) {
      ref.read(taskEvidenceProvider.notifier).submitEvidence(task.id);
      _showSubmittedMessage();
      return;
    }

    final checklist = _serverChecklist;
    if (checklist == null) {
      _showMessage('The checklist has not loaded yet.', isError: true);
      return;
    }
    if (!_canWork(task)) {
      _showMessage(
        'This work order is ${task.status.replaceAll('_', ' ').toLowerCase()} and cannot be submitted now.',
        isError: true,
      );
      return;
    }

    final overLimit = _checklist.where((item) {
      if (item.verdict == 'NA' || item.maxPhotos == null) return false;
      return evidenceList.where((e) => e.checklistItemId == item.id).length >
          item.maxPhotos!;
    }).toList();
    if (overLimit.isNotEmpty) {
      _showMessage(
        'Too many photos on ${overLimit.map((i) => '${i.itemNumber} (max ${i.maxPhotos})').join(', ')}. Detach the extras first.',
        isError: true,
      );
      return;
    }

    setState(() => _isSubmitting = true);
    try {
      // The engineer must be on site to submit. This is also the position the
      // submission is filed from.
      final position = await GeofenceService.currentPosition();
      final fence = GeofenceService.evaluate(
        siteLatitude: task.latitude,
        siteLongitude: task.longitude,
        radiusM: task.geofenceRadiusM,
        position: position,
      );
      if (!fence.allowed) {
        _showMessage(fence.blockedReason!, isError: true);
        return;
      }

      // Only photos on items being answered go with the submission; an N/A
      // item carries none.
      bool sending(ChecklistItem i) =>
          !i.isApproved && (only == null || only.contains(i.id));
      final answeredIds = _checklist
          .where((i) => i.verdict != 'NA' && sending(i))
          .map((i) => i.id)
          .toSet();
      final toSend = evidenceList
          .where(
            (e) =>
                e.checklistItemId != null &&
                answeredIds.contains(e.checklistItemId),
          )
          .map((e) => e.id)
          .toSet();

      final notReady = await ref
          .read(evidenceUploaderProvider)
          .uploadAndWait(task.id, toSend);
      if (notReady.isNotEmpty) {
        final firstError = notReady
            .map((e) => e.uploadError)
            .whereType<String>()
            .firstOrNull;
        _showMessage(
          '${notReady.length} photo(s) are not uploaded yet. ${firstError ?? 'They are still being checked; try again shortly.'}',
          isError: true,
        );
        return;
      }

      final uploaded = ref.read(taskEvidenceListProvider(task.id));
      final responses = <ItemResponse>[];
      for (final item in _checklist) {
        // Approved items are done; a partial submission carries only its own.
        if (!sending(item)) continue;
        final photos = uploaded
            .where((e) => e.checklistItemId == item.id && toSend.contains(e.id))
            .map((e) => e.mediaId)
            .toList();
        final remark = _remarks[item.id]?.trim();
        if (item.verdict == 'NA') {
          responses.add(
            ItemResponse(itemId: item.id, result: 'NA', description: remark),
          );
        } else if (item.isRequired ||
            photos.isNotEmpty ||
            item.verdict == 'PASS' ||
            (remark ?? '').isNotEmpty) {
          responses.add(
            ItemResponse(
              itemId: item.id,
              result: 'PASS',
              photoMediaIds: photos,
              description: remark,
            ),
          );
        }
      }

      _submissionKey ??= const Uuid().v4();
      await ref
          .read(taskRepositoryProvider)
          .submitChecklist(
            checklist: checklist,
            responses: responses,
            idempotencyKey: _submissionKey!,
            deviceId: await ref
                .read(tokenStorageProvider)
                .getOrCreateDeviceId(),
            latitude: position?.latitude,
            longitude: position?.longitude,
            partial: only != null,
          );
      _submissionKey = null;

      ref.read(taskEvidenceProvider.notifier).submitEvidence(task.id);
      // The N/A answers and remarks are on the server now; a rework starts
      // from that submission, on this phone or another, so the saved marks are
      // no longer needed.
      final owner = ref.read(sessionOwnerProvider);
      if (owner != null) unawaited(_marksStore.save(owner, task.id, null));
      if (mounted) setState(() => _justSubmitted = true);
      ref.invalidate(taskDetailProvider(task.id));
      ref.invalidate(assignedTasksProvider);
      _showSubmittedMessage();
      // The lock hands over to the work order's own status once it is re-read.
      try {
        await ref.read(taskDetailProvider(task.id).future);
        if (mounted) setState(() => _justSubmitted = false);
      } catch (_) {}
    } on ApiException catch (e) {
      _showMessage(e.message, isError: true);
    } catch (e) {
      _showMessage('Submission failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  void _showSubmittedMessage() {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: const Color(0xFF1B5E20),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        content: const Row(
          children: [
            Icon(Icons.check_circle_outline, color: Colors.white, size: 18),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Checklist & evidence successfully dispatched to QC Reviewer.',
                style: TextStyle(fontSize: 12, color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showIncompleteSubmissionSheet(
    TaskItem task,
    List<ChecklistItem> missingItems,
    List<TaskEvidence> evidenceList,
  ) {
    final ready = _readyForPartial(evidenceList);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          MediaQuery.of(ctx).viewInsets.bottom + 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.subtleDivider,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFEBEE),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.warning_amber_rounded,
                    color: Color(0xFFC62828),
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Checklist Evidence Incomplete',
                        style: AppTypography.titleMedium.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        '${missingItems.length} item(s) missing photo proof or N/A declaration',
                        style: AppTypography.caption.copyWith(
                          color: AppColors.statusBlockedText,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            const Text(
              'QC requires each checklist item to have watermarked photographic evidence attached from the in-app session, or be explicitly marked N/A.',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: missingItems.length,
                separatorBuilder: (context, index) => const SizedBox(height: 8),
                itemBuilder: (context, i) {
                  final missingItem = missingItems[i];
                  return Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.searchFieldBackground,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.subtleDivider),
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.darkSlate,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            missingItem.itemNumber,
                            style: const TextStyle(
                              fontSize: 10,
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            missingItem.title,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          height: 32,
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.darkSlate,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            icon: const Icon(
                              Icons.camera_alt_outlined,
                              size: 14,
                            ),
                            label: const Text(
                              'Click',
                              style: TextStyle(fontSize: 11),
                            ),
                            onPressed: () {
                              Navigator.pop(ctx);
                              _capturePhotoForItem(task, missingItem);
                            },
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            if (ready.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                'You can send the ${ready.length} finished item${ready.length == 1 ? '' : 's'} that allow partial submission (${ready.map((i) => i.itemNumber).join(', ')}) to QC now. The rest stays open for you to finish.',
                style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                height: 44,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2E7D32),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.send_rounded, size: 18),
                  label: Text(
                    'Submit ${ready.length} item${ready.length == 1 ? '' : 's'} for review',
                  ),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _submitChecklistToQC(
                      task,
                      evidenceList,
                      only: {for (final i in ready) i.id},
                    );
                  },
                ),
              ),
            ],
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Back to Checklist'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final taskAsync = ref.watch(taskDetailProvider(widget.task.id));
    final task = taskAsync.value ?? widget.task;
    final evidenceList = ref.watch(taskEvidenceListProvider(task.id));
    final canWork = _canWork(task);
    final unsentCount = _unsent(evidenceList).length;

    final dateStr = task.plannedCompletionAt != null
        ? DateFormat('d MMMM').format(task.plannedCompletionAt!)
        : 'Not set';

    final completedItemsCount = _checklist
        .where(
          (e) =>
              e.verdict == 'NA' ||
              evidenceList.any((ev) => ev.checklistItemId == e.id),
        )
        .length;

    return Scaffold(
      backgroundColor: AppColors.scaffoldBackground,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          task.siteCode ?? 'Task Detail',
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Top Summary Section
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Task Title & Header
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.primaryLavenderLight,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: const Icon(
                          Icons.inventory_2_outlined,
                          color: AppColors.darkSlate,
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              task.title,
                              style: AppTypography.headingMedium,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Site: ${task.siteCode ?? "N/A"} • ${task.siteName ?? task.category}',
                              style: AppTypography.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (task.note != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.searchFieldBackground,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.subtleDivider),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(
                            Icons.sticky_note_2_outlined,
                            size: 16,
                            color: AppColors.darkSlate,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  const TextSpan(
                                    text: 'Notes: ',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  TextSpan(text: task.note),
                                ],
                              ),
                              style: AppTypography.bodySmall.copyWith(
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),

                  // Two Summary Metric Cards (Deadline & Evidence)
                  Row(
                    children: [
                      Expanded(
                        child: Card(
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                            side: const BorderSide(
                              color: AppColors.subtleDivider,
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Deadline', style: AppTypography.caption),
                                const SizedBox(height: 4),
                                Row(
                                  children: [
                                    const Icon(
                                      Icons.calendar_month_outlined,
                                      size: 15,
                                      color: AppColors.darkSlate,
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        dateStr,
                                        style: AppTypography.titleMedium,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Card(
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                            side: const BorderSide(
                              color: AppColors.subtleDivider,
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'App Evidence',
                                  style: AppTypography.caption,
                                ),
                                const SizedBox(height: 4),
                                Row(
                                  children: [
                                    const Icon(
                                      Icons.photo_library_outlined,
                                      size: 15,
                                      color: AppColors.darkSlate,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      '${evidenceList.length} Photos',
                                      style: AppTypography.titleMedium,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  // Background Watermark Processing Banner
                  ValueListenableBuilder<int>(
                    valueListenable:
                        BackgroundWatermarkService.activeJobsNotifier,
                    builder: (context, activeCount, child) {
                      if (activeCount == 0) return const SizedBox.shrink();
                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEDE7F6),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFDDD7F7)),
                        ),
                        child: Row(
                          children: [
                            const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: AppColors.primaryLavenderDark,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Background Watermark: $activeCount photo(s) processing...',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.primaryLavenderDark,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),

                  // Segmented 2-Tab Header (Checklist & Site Map)
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: AppColors.searchFieldBackground,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: TabBar(
                      controller: _tabController,
                      indicatorSize: TabBarIndicatorSize.tab,
                      indicator: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.04),
                            blurRadius: 6,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      dividerColor: Colors.transparent,
                      labelColor: AppColors.darkSlate,
                      unselectedLabelColor: AppColors.textSecondary,
                      labelStyle: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                      tabs: [
                        Tab(
                          text:
                              'Checklist ($completedItemsCount/${_checklist.length})',
                        ),
                        const Tab(text: 'Site & Map'),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // Tab View Content
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    _buildChecklistTab(task, evidenceList),
                    _buildSiteInfoTab(task),
                  ],
                ),
              ),
            ),

            // Bottom Action Bar: OSM Map, Upload, and Submit to QC
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              decoration: BoxDecoration(
                color: Colors.white,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.05),
                    blurRadius: 10,
                    offset: const Offset(0, -4),
                  ),
                ],
              ),
              child: Row(
                children: [
                  // Upload photos to the bucket without submitting
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.darkSlate,
                          side: const BorderSide(
                            color: AppColors.darkSlate,
                            width: 1.2,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: _isUploading
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.cloud_upload_outlined, size: 18),
                        label: Text(
                          _isUploading
                              ? 'Uploading…'
                              : unsentCount > 0
                              ? 'Upload ($unsentCount)'
                              : 'Upload',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        onPressed: canWork && !_isUploading && !_isSubmitting
                            ? () => _uploadPhotos(task, evidenceList)
                            : null,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),

                  // Submit Checklist & Evidence to QC
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF2E7D32),
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: _isSubmitting
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.send_rounded, size: 18),
                        label: Text(
                          _isSubmitting ? 'Uploading…' : 'Submit',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        onPressed: _isSubmitting || _isUploading || !canWork
                            ? null
                            : () => _submitChecklistToQC(task, evidenceList),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChecklistTab(TaskItem task, List<TaskEvidence> evidenceList) {
    if (_loadingChecklist) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_checklistError != null ||
        (_checklist.isEmpty && !AppConfig.demoMode)) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.checklist_rtl_outlined,
                size: 44,
                color: AppColors.textSecondary,
              ),
              const SizedBox(height: 10),
              Text(
                _checklistError != null
                    ? 'Could not load the checklist'
                    : 'This checklist has no items',
                style: AppTypography.titleMedium,
              ),
              if (_checklistError != null) ...[
                const SizedBox(height: 4),
                Text(
                  _checklistError!,
                  style: AppTypography.bodySmall,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 10),
                TextButton(
                  onPressed: _loadChecklist,
                  child: const Text('Retry'),
                ),
              ],
            ],
          ),
        ),
      );
    }
    final unassignedPhotos = ref.watch(
      unassignedSessionPhotosProvider(task.id),
    );
    final itemsWithEvidence = _checklist
        .where(
          (item) =>
              item.isApproved ||
              item.verdict == 'NA' ||
              evidenceList.any((e) => e.checklistItemId == item.id),
        )
        .length;
    final canWork = _canWork(task);

    return ListView(
      padding: const EdgeInsets.only(top: 8, bottom: 20),
      children: [
        if (!canWork)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.searchFieldBackground,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.subtleDivider),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.lock_outline,
                  size: 18,
                  color: AppColors.textSecondary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _justSubmitted
                        ? 'Submitted. Photos and answers are now view-only.'
                        : switch (task.status) {
                            'REVIEWING' =>
                              'Submitted and waiting for QC review. Photos and answers are view-only until the reviewer responds.',
                            'COMPLETED' =>
                              'Approved by QC. This work order is complete and view-only.',
                            'CANCELLED' => 'This work order was cancelled.',
                            _ => 'This work order cannot be changed right now.',
                          },
                    style: AppTypography.bodySmall,
                  ),
                ),
              ],
            ),
          ),
        if (_review != null && task.status == 'RECTIFYING')
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.statusBlockedBg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.replay_rounded,
                      size: 18,
                      color: AppColors.statusBlockedText,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Sent back for rework'
                        '${_review!.rejectedCount > 0 ? ': ${_review!.rejectedCount} item${_review!.rejectedCount == 1 ? '' : 's'} rejected' : ''}',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: AppColors.statusBlockedText,
                        ),
                      ),
                    ),
                  ],
                ),
                if (_review!.comment != null &&
                    _review!.comment!.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Reviewer: ${_review!.comment}',
                    style: AppTypography.bodySmall,
                  ),
                ],
              ],
            ),
          ),
        // Checklist Evidence Progress Status Banner
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.subtleDivider),
          ),
          child: Row(
            children: [
              Icon(
                itemsWithEvidence == _checklist.length
                    ? Icons.verified
                    : Icons.verified_outlined,
                size: 18,
                color: itemsWithEvidence == _checklist.length
                    ? const Color(0xFF2E7D32)
                    : AppColors.primaryLavenderDark,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Cleared: $itemsWithEvidence of ${_checklist.length} items (Evidence/NA)',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.darkSlate,
                  ),
                ),
              ),
              if (unassignedPhotos.isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(right: 6),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF3E5F5),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '${unassignedPhotos.length} in Tray',
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: AppColors.primaryLavenderDark,
                    ),
                  ),
                ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: itemsWithEvidence == _checklist.length
                      ? const Color(0xFFE8F5E9)
                      : const Color(0xFFEDE7F6),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${_checklist.isEmpty ? 0 : (itemsWithEvidence / _checklist.length * 100).toInt()}%',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: itemsWithEvidence == _checklist.length
                        ? const Color(0xFF1B5E20)
                        : AppColors.primaryLavenderDark,
                  ),
                ),
              ),
            ],
          ),
        ),

        // List of Checklist Item Cards (Without tick checkbox; with 3 action buttons)
        ...List.generate(_checklist.length, (index) {
          final item = _checklist[index];
          final itemEvidence = evidenceList
              .where((e) => e.checklistItemId == item.id)
              .toList();
          final hasEvidence = itemEvidence.isNotEmpty;
          final isNA = item.verdict == 'NA';
          final itemCanWork = canWork && !item.isApproved;

          return Card(
            margin: const EdgeInsets.only(bottom: 12),
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(
                color: isNA
                    ? AppColors.subtleDivider
                    : hasEvidence
                    ? const Color(0xFF2E7D32).withValues(alpha: 0.4)
                    : AppColors.subtleDivider,
                width: hasEvidence ? 1.4 : 1,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Top Row: Item Number Pill + Title + Status Badge (NO TICK CHECKBOX!)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2.5,
                        ),
                        decoration: BoxDecoration(
                          color: isNA
                              ? AppColors.textTertiary
                              : AppColors.darkSlate,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          item.itemNumber,
                          style: const TextStyle(
                            fontSize: 10,
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          item.title,
                          style: AppTypography.bodyMedium.copyWith(
                            fontWeight: FontWeight.w600,
                            color: isNA
                                ? AppColors.textTertiary
                                : AppColors.textPrimary,
                            decoration: isNA
                                ? TextDecoration.lineThrough
                                : null,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),

                      // Status Badge
                      if (item.isApproved)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFE8F5E9),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: const Color(0xFFC8E6C9)),
                          ),
                          child: const Text(
                            'QC APPROVED',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF1B5E20),
                            ),
                          ),
                        )
                      else if (isNA)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEEEEEE),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: AppColors.subtleDivider),
                          ),
                          child: const Text(
                            'N/A',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        )
                      else if (hasEvidence)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFE8F5E9),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: const Color(0xFFC8E6C9)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.verified,
                                size: 12,
                                color: Color(0xFF1B5E20),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'COMPLETED (${itemEvidence.length})',
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF1B5E20),
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFF3E0),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: const Color(0xFFFFE0B2)),
                          ),
                          child: const Text(
                            'PENDING EVIDENCE',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFFE65100),
                            ),
                          ),
                        ),
                    ],
                  ),

                  if (_review?.items[item.id]?.isRejected ?? false) ...[
                    const SizedBox(height: 6),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppColors.statusBlockedBg,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        'Rejected by QC'
                        '${(_review!.items[item.id]!.note ?? '').isNotEmpty ? ': ${_review!.items[item.id]!.note}' : ''}',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppColors.statusBlockedText,
                        ),
                      ),
                    ),
                  ],
                  if (item.guidanceText != null &&
                      item.guidanceText!.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      item.guidanceText!,
                      style: AppTypography.caption.copyWith(
                        color: AppColors.textSecondary,
                        fontStyle: FontStyle.italic,
                        fontSize: 11,
                      ),
                    ),
                  ],

                  // Remark: anything the QC reviewer should know about this item.
                  if (itemCanWork || (_remarks[item.id] ?? '').isNotEmpty) ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: _remarkController(item.id),
                      enabled: itemCanWork,
                      minLines: 1,
                      maxLines: 4,
                      textCapitalization: TextCapitalization.sentences,
                      inputFormatters: [LengthLimitingTextInputFormatter(5000)],
                      style: const TextStyle(fontSize: 13),
                      decoration: InputDecoration(
                        isDense: true,
                        filled: true,
                        fillColor: AppColors.searchFieldBackground,
                        labelText: 'Remark',
                        hintText: 'Add a remark for this item (optional)',
                        prefixIcon: const Icon(
                          Icons.edit_note_rounded,
                          size: 20,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide.none,
                        ),
                      ),
                      onChanged: (text) => _onRemarkChanged(item.id, text),
                    ),
                  ],

                  // Inline Evidence Thumbnails Strip (Stored in app private storage only)
                  if (hasEvidence) ...[
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 82,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: itemEvidence.length,
                        separatorBuilder: (context, index) =>
                            const SizedBox(width: 8),
                        itemBuilder: (context, thumbIdx) {
                          final ev = itemEvidence[thumbIdx];
                          return Stack(
                            children: [
                              InkWell(
                                onTap: () {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute<void>(
                                      builder: (_) =>
                                          PhotoPreviewModal(evidence: ev),
                                    ),
                                  );
                                },
                                borderRadius: BorderRadius.circular(10),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: SizedBox(
                                    width: 78,
                                    height: 82,
                                    child: Image.file(
                                      File(ev.filePath),
                                      fit: BoxFit.cover,
                                      errorBuilder:
                                          (context, error, stackTrace) =>
                                              Container(
                                                color: AppColors
                                                    .searchFieldBackground,
                                                child: const Icon(
                                                  Icons.broken_image_outlined,
                                                  size: 20,
                                                ),
                                              ),
                                    ),
                                  ),
                                ),
                              ),
                              Positioned(
                                left: 3,
                                bottom: 3,
                                child: _UploadStatusBadge(
                                  evidence: ev,
                                  onRetry: () => ref
                                      .read(evidenceUploaderProvider)
                                      .upload(task.id, ev.id),
                                ),
                              ),
                              // Detach [X] Button
                              if (itemCanWork)
                                Positioned(
                                  top: 3,
                                  right: 3,
                                  child: InkWell(
                                    onTap: () {
                                      ref
                                          .read(taskEvidenceProvider.notifier)
                                          .detachFromItem(
                                            taskId: task.id,
                                            evidenceId: ev.id,
                                          );
                                      final remaining = itemEvidence.length - 1;
                                      if (remaining == 0 &&
                                          item.verdict != 'NA') {
                                        setState(() {
                                          _checklist[index] = item.copyWith(
                                            isCompleted: false,
                                            verdict: 'PENDING',
                                          );
                                        });
                                      }
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.all(2),
                                      decoration: const BoxDecoration(
                                        color: Colors.black54,
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(
                                        Icons.close,
                                        size: 13,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                    ),
                  ],

                  const SizedBox(height: 12),
                  const Divider(color: AppColors.subtleDivider, height: 1),
                  const SizedBox(height: 10),

                  // 3 Dedicated Action Buttons: [N/A] | [Browse (count)] | [Click Image]
                  Row(
                    children: [
                      // 1. [N/A] Button
                      Expanded(
                        flex: 3,
                        child: SizedBox(
                          height: 36,
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              backgroundColor: isNA
                                  ? AppColors.darkSlate
                                  : Colors.white,
                              foregroundColor: isNA
                                  ? Colors.white
                                  : AppColors.textSecondary,
                              side: BorderSide(
                                color: isNA
                                    ? AppColors.darkSlate
                                    : AppColors.subtleDivider,
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 2,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            onPressed: itemCanWork
                                ? () => _toggleItemNA(task, index)
                                : null,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                isNA ? 'N/A Active' : 'N/A',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: isNA
                                      ? FontWeight.bold
                                      : FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),

                      // 2. [Browse] Button (Shows unassigned session photos count)
                      Expanded(
                        flex: 4,
                        child: SizedBox(
                          height: 36,
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              backgroundColor: unassignedPhotos.isNotEmpty
                                  ? const Color(0xFFF3E5F5)
                                  : Colors.white,
                              foregroundColor: AppColors.primaryLavenderDark,
                              side: const BorderSide(color: Color(0xFFDDD7F7)),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            icon: const Icon(
                              Icons.photo_library_outlined,
                              size: 14,
                            ),
                            label: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                unassignedPhotos.isNotEmpty
                                    ? 'Browse (${unassignedPhotos.length})'
                                    : 'Browse',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            onPressed: itemCanWork
                                ? () => _openSessionPhotoBrowser(task, item)
                                : null,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),

                      // 3. [Click Image] Button
                      Expanded(
                        flex: 4,
                        child: SizedBox(
                          height: 36,
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.darkSlate,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            icon: const Icon(
                              Icons.camera_alt_outlined,
                              size: 14,
                            ),
                            label: const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                'Take Photos',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            onPressed: item.acceptsPhotos && itemCanWork
                                ? () => _capturePhotoForItem(task, item)
                                : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildSiteInfoTab(TaskItem task) {
    return ListView(
      padding: const EdgeInsets.only(top: 8, bottom: 20),
      children: [
        Card(
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: AppColors.subtleDivider),
          ),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Site Identification & GPS',
                      style: AppTypography.titleLarge,
                    ),
                    IconButton.filledTonal(
                      style: IconButton.styleFrom(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      icon: const Icon(Icons.map_outlined, size: 20),
                      tooltip: 'View Interactive Map',
                      onPressed: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                            builder: (_) => SiteMapScreen(
                              initialLatitude: task.latitude,
                              initialLongitude: task.longitude,
                              siteCode: task.siteCode,
                              siteName: task.siteName,
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    const Icon(
                      Icons.apartment_outlined,
                      size: 18,
                      color: AppColors.darkSlate,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Site Code: ${task.siteCode ?? "—"}',
                      style: AppTypography.bodyMedium.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    const Icon(
                      Icons.location_on_outlined,
                      size: 18,
                      color: AppColors.darkSlate,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      task.latitude != null
                          ? 'Lat: ${task.latitude!.toStringAsFixed(5)}'
                          : 'Lat: not recorded',
                      style: AppTypography.bodyMedium,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    const Icon(
                      Icons.explore_outlined,
                      size: 18,
                      color: AppColors.darkSlate,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      task.longitude != null
                          ? 'Long: ${task.longitude!.toStringAsFixed(5)}'
                          : 'Long: not recorded',
                      style: AppTypography.bodyMedium,
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  height: 44,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primaryLavenderDark,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.map_outlined, size: 18),
                    label: const Text(
                      'Open Full Site & Route Map',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => SiteMapScreen(
                            initialLatitude: task.latitude,
                            initialLongitude: task.longitude,
                            siteCode: task.siteCode,
                            siteName: task.siteName,
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 16),
                const Divider(color: AppColors.subtleDivider),
                const SizedBox(height: 10),
                Row(
                  children: [
                    const Icon(
                      Icons.verified_outlined,
                      size: 16,
                      color: Color(0xFF2E7D32),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Stateless Verification Active',
                      style: AppTypography.bodySmall.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Hardware camera photos capture live GPS to guarantee physical site presence for QC audit.',
                  style: AppTypography.caption,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Where a photo is on its way to the server: uploading, verified, or failed
/// (tap to retry).
class _UploadStatusBadge extends StatelessWidget {
  const _UploadStatusBadge({required this.evidence, required this.onRetry});

  final TaskEvidence evidence;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    if (AppConfig.demoMode) return const SizedBox.shrink();
    final (
      IconData icon,
      Color color,
      String tip,
    ) = switch (evidence.uploadStatus) {
      EvidenceUploadStatus.ready || EvidenceUploadStatus.attached => (
        Icons.cloud_done,
        const Color(0xFF2E7D32),
        'Uploaded',
      ),
      EvidenceUploadStatus.uploading || EvidenceUploadStatus.verifying => (
        Icons.cloud_upload_outlined,
        AppColors.primaryLavenderDark,
        'Uploading',
      ),
      EvidenceUploadStatus.failed || EvidenceUploadStatus.rejected => (
        Icons.cloud_off,
        AppColors.statusBlockedText,
        evidence.uploadError ?? 'Upload failed. Tap to retry.',
      ),
      _ => (Icons.cloud_queue, AppColors.textSecondary, 'Waiting to upload'),
    };
    final failed =
        evidence.uploadStatus == EvidenceUploadStatus.failed ||
        evidence.uploadStatus == EvidenceUploadStatus.rejected;
    return Tooltip(
      message: tip,
      child: InkWell(
        onTap: failed ? onRetry : null,
        child: Container(
          padding: const EdgeInsets.all(2),
          decoration: const BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
          ),
          child: evidence.isUploading
              ? SizedBox(
                  width: 13,
                  height: 13,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.6,
                    color: color,
                  ),
                )
              : Icon(icon, size: 13, color: color),
        ),
      ),
    );
  }
}
