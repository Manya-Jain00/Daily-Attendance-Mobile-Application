import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/data/company_repository.dart';
import '../../core/data/employee_repository.dart';
import '../../core/models/access.dart';
import '../../core/models/app_user.dart';
import '../../shared/widgets/load_state.dart';
import '../../shared/widgets/role_names_scope.dart';
import '../../shared/widgets/role_shell.dart';
import '../auth/auth_scope.dart';
import '../auth/auth_service.dart';
import '../director/advances_page.dart';
import '../director/dashboard_page.dart';
import '../director/pay_periods_page.dart';
import '../director/people_page.dart';
import '../director/reports_page.dart';
import '../director/settings_page.dart';
import '../director/teams_page.dart';
import '../supervisor/employees_page.dart';
import '../chat/chat_page.dart';
import '../expenses/expenses_page.dart';
import '../machinery/machinery_page.dart';

/// Custom access (stored as the accountant role): the director's tabs, but
/// only those their designation lets them see, and in each only the changes
/// it ticks ([AppUser.perms]). The security rules check the same rights.
/// Personnel and deleting the company stay with director access.
class AccountantHomeScreen extends StatefulWidget {
  const AccountantHomeScreen({super.key});

  @override
  State<AccountantHomeScreen> createState() => _AccountantHomeScreenState();
}

class _AccountantHomeScreenState extends State<AccountantHomeScreen> {
  CompanyRepository? _repository;
  EmployeeRepository? _attendance;
  String? _openedFor;
  Set<Perm> _openedPerms = const {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Reopened when the director changes what their designation allows, so
    // the tabs follow. Kept while signing out, so the pages don't flash
    // empty on the way out.
    final session = AuthScope.of(context).session;
    if (session is SignedIn &&
        (session.user.phone != _openedFor ||
            !setEquals(session.user.perms, _openedPerms))) {
      _openedFor = session.user.phone;
      _openedPerms = session.user.perms;
      _repository = CompanyDataScope.of(context)(session.user);
      _attendance = EmployeeDataScope.of(context)(session.user);
    }
  }

  @override
  Widget build(BuildContext context) {
    final repository = _repository;
    final attendance = _attendance;
    if (repository == null || attendance == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    bool can(Perm p) => attendance.can(p);
    return RoleShell(
      // A new key when the rights change, so the tab pages start afresh.
      key: ObjectKey(attendance),
      actions: [
        // Everyone has the chat (Phase 21), even without the register.
        ChatButton(repository: attendance),
        if (MachineryPage.opensFor(attendance))
          MachineryButton(repository: attendance),
        if (ExpensesPage.opensFor(attendance.expenses))
          ExpensesButton(repository: attendance.expenses),
      ],
      empty: EmptyState(
        icon: Icons.lock_outline,
        title: 'Nothing to show yet',
        message:
            'Your designation does not let you see anything yet. Ask your '
            '${namesOf(context).director.word} to change it in Settings, '
            'then Personnel.',
      ),
      tabs: [
        if (can(Perm.attendanceSee))
          ShellTab(
            label: 'Dashboard',
            icon: Icons.dashboard_outlined,
            selectedIcon: Icons.dashboard,
            page: DashboardPage(
              key: ObjectKey(attendance),
              repository: attendance,
            ),
          ),
        if (can(Perm.teamsSee))
          ShellTab(
            label: 'Teams',
            icon: Icons.groups_outlined,
            selectedIcon: Icons.groups,
            page: TeamsPage(
              repository: repository,
              location: attendance.location,
              canEdit: can(Perm.teamsEdit),
              canDelete: can(Perm.teamsDelete),
            ),
          ),
        if (can(Perm.employeesSee))
          ShellTab(
            label: namesOf(context).employee.titles,
            icon: Icons.people_outline,
            selectedIcon: Icons.people,
            page: EmployeesPage(
              key: ObjectKey(attendance),
              repository: attendance,
            ),
          ),
        if (can(Perm.peopleSee))
          ShellTab(
            label: 'People',
            icon: Icons.badge_outlined,
            selectedIcon: Icons.badge,
            page: PeoplePage(
              repository: repository,
              isDirector: false,
              canEdit: can(Perm.peopleEdit),
              canDeactivate: can(Perm.peopleDeactivate),
              canDelete: can(Perm.peopleDelete),
            ),
          ),
        if (can(Perm.reportsSee))
          ShellTab(
            label: 'Reports',
            icon: Icons.insert_chart_outlined,
            selectedIcon: Icons.insert_chart,
            page: ReportsPage(
              key: ObjectKey(attendance),
              repository: attendance,
            ),
          ),
        // Advance payments open from Reports; without Reports, a tab of
        // their own.
        if (can(Perm.advancesAdd) && !can(Perm.reportsSee))
          ShellTab(
            label: 'Advances',
            icon: Icons.payments_outlined,
            selectedIcon: Icons.payments,
            page: AdvancesPage(
              key: ObjectKey(attendance),
              repository: attendance,
              asTab: true,
            ),
          ),
        // Pay periods too (Phase 25).
        if (can(Perm.wagesRecord) && !can(Perm.reportsSee))
          ShellTab(
            label: 'Pay periods',
            icon: Icons.event_available_outlined,
            selectedIcon: Icons.event_available,
            page: PayPeriodsPage(
              key: ObjectKey(attendance),
              repository: attendance,
              asTab: true,
            ),
          ),
        if (can(Perm.settingsSee))
          ShellTab(
            label: 'Settings',
            icon: Icons.settings_outlined,
            selectedIcon: Icons.settings,
            page: SettingsPage(
              repository: repository,
              location: attendance.location,
              canEdit: can(Perm.settingsEdit),
              managesPersonnel: false,
            ),
          ),
      ],
    );
  }
}
