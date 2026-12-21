import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/data/company_repository.dart';
import '../../core/models/app_user.dart';
import '../../core/models/designation.dart';
import '../../core/phone_number.dart';
import '../../shared/widgets/brand_app_bar.dart';
import '../../shared/widgets/load_state.dart';
import '../../shared/widgets/person_avatar.dart';
import '../auth/auth_scope.dart';
import '../auth/auth_service.dart';
import '../../shared/widgets/role_names_scope.dart';
import '../../core/models/role_names.dart';

/// Director, supervisor or accountant: their own name, the mobile number
/// they log in with, and their photo, which they can change here. Logging
/// out is here too.
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  bool _saving = false;

  /// The company's designations, to show this person's (e.g. "IT") rather
  /// than their access. Only opened for someone who has a designation.
  Stream<List<Designation>>? _designations;
  String? _designationsFor;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final session = AuthScope.of(context).session;
    final user = session is SignedIn ? session.user : null;
    final key = user?.designationId == null
        ? null
        : '${user!.companyId}/${user.phone}';
    if (key != _designationsFor) {
      _designationsFor = key;
      _designations = key == null
          ? null
          : CompanyDataScope.of(context)(user!).watchDesignations();
    }
  }

  Future<void> _setPhoto(Uint8List? photo) async {
    setState(() => _saving = true);
    try {
      await AuthScope.of(context).setMyPhoto(photo);
      if (mounted) {
        showMessage(context, photo == null ? 'Photo removed' : 'Photo saved');
      }
    } on AuthFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _logOut() async {
    final auth = AuthScope.of(context);
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Log out?'),
        content: const Text('To log in again you will need a new code by SMS.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Log out'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    // The router moves to the login screen once signed out, which closes
    // this page along with the home screen under it.
    await auth.signOut();
  }

  @override
  Widget build(BuildContext context) {
    final session = AuthScope.of(context).session;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: const BrandAppBar(title: 'My profile'),
      body: session is! SignedIn
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(24),
              children: [
                PhotoField(
                  name: session.user.name,
                  photo: session.user.photo,
                  onChanged: _saving ? null : _setPhoto,
                ),
                if (_saving)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: LinearProgressIndicator(),
                  ),
                const SizedBox(height: 16),
                Card(
                  margin: EdgeInsets.zero,
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(Icons.person_outline),
                        title: Text(session.user.name),
                        subtitle: const Text('Full name'),
                      ),
                      const Divider(height: 1),
                      ListTile(
                        leading: const Icon(Icons.phone_outlined),
                        title: Text(PhoneNumber.format(session.user.phone)),
                        subtitle: const Text(
                          'Mobile number registered with the app',
                        ),
                      ),
                      const Divider(height: 1),
                      StreamBuilder<List<Designation>>(
                        stream: _designations,
                        builder: (context, snap) => ListTile(
                          leading: const Icon(Icons.badge_outlined),
                          title: Text(
                            designationLabel(
                              session.user,
                              snap.data,
                              namesOf(context),
                            ),
                          ),
                          subtitle: const Text('Designation'),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  session.user.role == UserRole.director
                      ? 'Your name and number are set when the company is '
                            'created.'
                      : 'To change your name or number, ask your '
                            '${namesOf(context).director.word}.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 24),
                OutlinedButton.icon(
                  onPressed: _saving ? null : _logOut,
                  icon: const Icon(Icons.logout),
                  label: const Text('Log out'),
                ),
              ],
            ),
    );
  }
}

/// The name of [user]'s designation (e.g. "IT"). The director who set up the
/// company has none and is shown as the Director; while [designations] are
/// loading, or for someone without one, it falls back to their access.
String designationLabel(
  AppUser user,
  List<Designation>? designations,
  RoleNames names,
) {
  final id = user.designationId;
  if (id != null && designations != null) {
    for (final d in designations) {
      if (d.id == id) return d.name;
    }
  }
  return roleLabel(user.role, names);
}

String roleLabel(UserRole role, RoleNames names) => switch (role) {
  UserRole.director => names.director.title,
  UserRole.supervisor => names.supervisor.title,
  UserRole.accountant => 'Custom',
};
