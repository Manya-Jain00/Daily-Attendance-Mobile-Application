import 'package:material_ui/material_ui.dart';

import '../../core/data/company_repository.dart';
import '../../core/data/employee_repository.dart';
import '../../core/export/attendance_workbook.dart';
import '../../core/export/xlsx.dart';
import '../../core/models/attendance_report.dart';
import '../../core/models/day.dart';
import '../../core/models/month.dart';
import '../../shared/widgets/brand_app_bar.dart';
import '../../shared/widgets/error_banner.dart';
import '../../shared/widgets/load_state.dart';
import '../../shared/widgets/role_names_scope.dart';
import 'reports_page.dart';

/// Settings → Delete company. Deleting can't be undone, so the director
/// first downloads every month's attendance as one Excel file (a sheet per
/// month), then types the company name to confirm.
///
/// Everything goes: people (their numbers are free again, the director's
/// too), employees, teams, designations, rates, lists and attendance. The
/// director then lands on company set-up.
class DeleteCompanyPage extends StatefulWidget {
  const DeleteCompanyPage({
    super.key,
    required this.repository,
    required this.attendance,
    required this.companyName,
    this.share = shareWithPhone,
  });

  final CompanyRepository repository;

  /// For the Excel file of all the attendance.
  final EmployeeRepository attendance;
  final String companyName;
  final ShareFile share;

  @override
  State<DeleteCompanyPage> createState() => _DeleteCompanyPageState();
}

class _DeleteCompanyPageState extends State<DeleteCompanyPage> {
  final _confirm = TextEditingController();

  /// The Excel file was shared (or there was no attendance to keep).
  bool _downloaded = false;
  bool _preparing = false;
  bool _deleting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _confirm.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _confirm.dispose();
    super.dispose();
  }

  bool get _nameMatches =>
      _confirm.text.trim().toLowerCase() ==
      widget.companyName.trim().toLowerCase();

  /// A report for every month with attendance or advances, oldest first;
  /// empty when there was neither.
  Future<List<AttendanceReport>> _reports() async {
    final repo = widget.attendance;
    final sheets = await repo
        .watchAttendance(Day(2020, 1, 1), Day.today().next)
        .first;
    final advances = await repo
        .watchAdvances(Day(2020, 1, 1), Day.today().next)
        .first;
    if (sheets.isEmpty && advances.isEmpty) return const [];
    final employees = await repo.watchEmployees().first;
    final teams = await repo.watchTeams().first;
    final rosters = await repo.watchRosters(Month.now()).first;
    final rates = await repo.watchRates().first;
    final periods = await repo
        .watchPayPeriods(Day(2020, 1, 1), Day.today().next)
        .first;
    final teamIds = {
      for (final t in teams) t.id,
      for (final s in sheets) s.teamId,
    };
    final months = {
      for (final s in sheets) s.date.monthOf.key,
      for (final a in advances) a.date.monthOf.key,
    }.toList()..sort();
    return [
      for (final key in months)
        AttendanceReport(
          period: ReportPeriod.month(Month.tryParse(key)!),
          employees: employees,
          rosters: rosters,
          teamIds: teamIds,
          sheets: sheets,
          rates: rates,
          advances: advances,
          payPeriods: periods,
        ),
    ];
  }

  Future<void> _download(Rect? origin) async {
    setState(() {
      _preparing = true;
      _error = null;
    });
    try {
      final reports = await _reports();
      if (!mounted) return;
      if (reports.isEmpty) {
        setState(() => _downloaded = true);
        showMessage(
          context,
          'No attendance or advances were ever entered: nothing to keep.',
        );
        return;
      }
      final teams = await widget.attendance.watchTeams().first;
      if (!mounted) return;
      await widget.share(
        fileName: 'attendance-all-months.xlsx',
        bytes: attendanceArchive(reports, {
          for (final t in teams) t.id: t.name,
        }, names: namesOf(context)),
        mimeType: xlsxMimeType,
        subject: 'Attendance, all months, ${widget.companyName}',
        origin: origin,
      );
      if (mounted) setState(() => _downloaded = true);
    } on DataFailure catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not make the Excel file: $e');
    } finally {
      if (mounted) setState(() => _preparing = false);
    }
  }

  Future<void> _delete() async {
    if (!_downloaded || !_nameMatches || _deleting) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _deleting = true;
      _error = null;
    });
    try {
      // Ends with the director's own profile, which signs them out of the
      // company: the app then shows company set-up instead of this page.
      await widget.repository.deleteCompany();
    } on DataFailure catch (e) {
      if (mounted) {
        setState(
          () => _error =
              '${e.message} Nothing is lost by trying again: it carries on '
              'where it stopped.',
        );
      }
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final error = theme.colorScheme.error;
    final busy = _preparing || _deleting;
    final names = namesOf(context);
    return Scaffold(
      appBar: const BrandAppBar(title: 'Delete company'),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Icon(Icons.warning_amber_rounded, size: 48, color: error),
          const SizedBox(height: 12),
          Text(
            'Delete ${widget.companyName}?',
            style: theme.textTheme.titleLarge,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          Text(
            'Everything in the company is deleted for good: every '
            '${names.employee.word}, team, designation, daily rate, list and '
            'day of attendance. Everyone who logs in is removed, you too, so '
            'all the mobile numbers can be used again, in a new company or '
            'another one. This cannot be undone.',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 24),
          _Step(
            number: 1,
            done: _downloaded,
            title: 'Download the attendance',
            text:
                'One Excel file with a sheet for every month, with the '
                'advances. Save it '
                'somewhere safe, such as Drive or email.',
            child: Builder(
              builder: (context) => OutlinedButton.icon(
                onPressed: busy
                    ? null
                    : () {
                        final box = context.findRenderObject() as RenderBox?;
                        _download(
                          box == null
                              ? null
                              : box.localToGlobal(Offset.zero) & box.size,
                        );
                      },
                icon: _preparing
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.download_outlined),
                label: Text(_downloaded ? 'Download again' : 'Download Excel'),
              ),
            ),
          ),
          const SizedBox(height: 16),
          _Step(
            number: 2,
            done: _downloaded && _nameMatches,
            title: 'Type the company name',
            text: 'To confirm: ${widget.companyName}',
            child: TextField(
              controller: _confirm,
              enabled: _downloaded && !busy,
              textCapitalization: TextCapitalization.words,
              decoration: InputDecoration(
                labelText: 'Company name',
                helperText: _downloaded ? null : 'Download the Excel first',
              ),
              onSubmitted: (_) => _delete(),
            ),
          ),
          const SizedBox(height: 24),
          if (_error != null) ...[
            ErrorBanner(message: _error!),
            const SizedBox(height: 16),
          ],
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: error,
              foregroundColor: theme.colorScheme.onError,
            ),
            onPressed: _downloaded && _nameMatches && !busy ? _delete : null,
            icon: _deleting
                ? SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: theme.colorScheme.onError,
                    ),
                  )
                : const Icon(Icons.delete_forever_outlined),
            label: Text(_deleting ? 'Deleting…' : 'Delete company'),
          ),
        ],
      ),
    );
  }
}

/// A numbered step, ticked when [done].
class _Step extends StatelessWidget {
  const _Step({
    required this.number,
    required this.done,
    required this.title,
    required this.text,
    required this.child,
  });

  final int number;
  final bool done;
  final String title;
  final String text;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 14,
                  backgroundColor: done
                      ? theme.colorScheme.primary
                      : theme.colorScheme.surfaceContainerHighest,
                  foregroundColor: done
                      ? theme.colorScheme.onPrimary
                      : theme.colorScheme.onSurfaceVariant,
                  child: done
                      ? const Icon(Icons.check, size: 16)
                      : Text('$number'),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(title, style: theme.textTheme.titleMedium),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              text,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}
