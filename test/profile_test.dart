import 'package:daily_attendance/app.dart';
import 'package:daily_attendance/core/models/app_user.dart';
import 'package:daily_attendance/core/models/designation.dart';
import 'package:daily_attendance/features/auth/auth_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_auth_service.dart';
import 'fake_company_repository.dart';
import 'fake_employee_repository.dart';

void main() {
  late FakeCompanyRepository company;
  late FakeEmployeeRepository employees;

  setUp(() {
    company = FakeCompanyRepository();
    employees = FakeEmployeeRepository();
  });

  Future<void> openProfile(WidgetTester tester, AppUser user) async {
    tester.view
      ..physicalSize = const Size(420, 2600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    employees.isDirector = user.role == UserRole.director;
    await tester.pumpWidget(
      DailyAttendanceApp(
        auth: FakeAuthService(initial: SignedIn(user)),
        openCompany: (_) => company,
        openEmployees: (_) => employees,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('My profile'));
    await tester.pumpAndSettle();
  }

  testWidgets('My profile shows the designation, not the access', (
    tester,
  ) async {
    const it = Designation(id: 'it', name: 'IT', access: UserRole.director);
    company.designations.add(it);
    await openProfile(
      tester,
      const AppUser(
        phone: '+919000000021',
        companyId: 'company-1',
        role: UserRole.director,
        name: 'Test IT',
        designationId: 'it',
      ),
    );

    expect(find.text('IT'), findsOneWidget);
    expect(find.text('Designation'), findsOneWidget);
    expect(find.text('Director'), findsNothing);
  });

  testWidgets('the director who set up the company is shown as Director', (
    tester,
  ) async {
    await openProfile(tester, directorUser);
    expect(find.text('Director'), findsOneWidget);
  });

  testWidgets('a supervisor sees their designation', (tester) async {
    await openProfile(
      tester,
      const AppUser(
        phone: '+919000000011',
        companyId: 'company-1',
        role: UserRole.supervisor,
        name: 'Test Supervisor',
        teamIds: ['team-1'],
        designationId: Designation.supervisorId,
      ),
    );
    expect(find.text(supervisorDesignation.name), findsOneWidget);
  });
}
