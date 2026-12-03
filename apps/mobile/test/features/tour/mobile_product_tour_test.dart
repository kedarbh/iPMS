import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/features/tour/presentation/mobile_product_tour.dart';

String words(String role, {bool showsFinance = true}) => MobileProductTour.getStepsForRole(role, showsFinance: showsFinance)
    .map((s) => '${s.title} ${s.description}')
    .join(' ')
    .toLowerCase();

void main() {
  test('keeps money out of the field engineer tour', () {
    final text = words('FIELD_ENGINEER');
    expect(text, contains('work order'));
    expect(text, isNot(matches(RegExp('financ|advance|claim|disburse|voucher|payment|expense|budget'))));
  });

  test('keeps checklists and QC review out of the finance tour', () {
    final text = words('FINANCE');
    expect(text, contains('pay'));
    expect(text, isNot(matches(RegExp('checklist|work order|qc'))));
  });

  test('never points at the Finance tab for someone who does not have it', () {
    for (final role in ['PROJECT_MANAGER', 'PROJECT_DIRECTOR', 'FINANCE']) {
      expect(words(role, showsFinance: false), isNot(contains('finance tab')), reason: role);
    }
  });

  test('gives every role its own tour, opening with a centred welcome', () {
    final seen = <String>{};
    for (final role in ['FIELD_ENGINEER', 'QC_MANAGER', 'PROJECT_MANAGER', 'PROJECT_DIRECTOR', 'FINANCE', 'SUPER_ADMIN', 'VIEWER']) {
      final steps = MobileProductTour.getStepsForRole(role, showsFinance: true);
      expect(steps.first.targetKey, isNull, reason: role);
      expect(seen.add(steps.first.description), isTrue, reason: '$role repeats another role\'s welcome');
    }
  });

  test('reads a role from its code or its display name', () {
    expect(MobileProductTour.roleFor('FIELD_ENGINEER'), TourRole.engineer);
    expect(MobileProductTour.roleFor('Field Engineer'), TourRole.engineer);
    expect(MobileProductTour.roleFor('QC Manager'), TourRole.qc);
    expect(MobileProductTour.roleFor('Super Administrator'), TourRole.admin);
    expect(MobileProductTour.roleFor(null), TourRole.viewer);
  });

  test('remembers the tour per role', () {
    expect(MobileProductTour.seenScope('FIELD_ENGINEER'), isNot(MobileProductTour.seenScope('FINANCE')));
  });
}
