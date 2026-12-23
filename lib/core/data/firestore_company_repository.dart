import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart' hide GeoPoint;

import '../models/access.dart';
import '../models/app_user.dart';
import '../models/company.dart';
import '../models/designation.dart';
import '../models/geo.dart';
import '../models/machine.dart';
import '../models/month.dart';
import '../models/roster.dart';
import 'company_repository.dart';
import 'firestore_helpers.dart';

/// [CompanyRepository] backed by Firestore, for the company of [director]
/// (or of an accountant, who only reads it).
class FirestoreCompanyRepository implements CompanyRepository {
  FirestoreCompanyRepository(this.director, {FirebaseFirestore? firestore})
    : _db = firestore ?? FirebaseFirestore.instance;

  final AppUser director;
  final FirebaseFirestore _db;

  DocumentReference<Map<String, dynamic>> get _company =>
      _db.collection('companies').doc(director.companyId);

  CollectionReference<Map<String, dynamic>> get _teams =>
      _company.collection('teams');

  CollectionReference<Map<String, dynamic>> get _users =>
      _db.collection('users');

  /// Everyone in this company. The security rules only let a director list the
  /// profiles of their own company, so the filter is required.
  Query<Map<String, dynamic>> get _companyUsers =>
      _users.where('companyId', isEqualTo: director.companyId);

  @override
  Stream<Company> watchCompany() => friendlyErrors(
    _company.snapshots().map((s) => Company.fromMap(s.data() ?? const {})),
  );

  @override
  Stream<List<Team>> watchTeams() => friendlyErrors(
    _teams.snapshots().map(
      (q) =>
          q.docs.map((d) => Team.fromMap(d.id, d.data())).toList()
            ..sort((a, b) => compareByName(a.name, b.name)),
    ),
  );

  @override
  Stream<List<AppUser>> watchSupervisors() => _watchRole(UserRole.supervisor);

  @override
  Stream<List<AppUser>> watchPeople() => friendlyErrors(
    _companyUsers.snapshots().map(
      (q) =>
          q.docs
              .map((d) => AppUser.fromMap(d.id, plainData(d.data())))
              .nonNulls
              .toList()
            ..sort((a, b) => compareByName(a.name, b.name)),
    ),
  );

  CollectionReference<Map<String, dynamic>> get _designations =>
      _company.collection('designations');

  @override
  Stream<List<Designation>> watchDesignations() => friendlyErrors(
    _designations.snapshots().map(
      (q) =>
          q.docs
              .map((d) => Designation.fromMap(d.id, d.data()))
              .nonNulls
              .toList()
            ..sort(Designation.compareByName),
    ),
  );

  CollectionReference<Map<String, dynamic>> get _deletedPeople =>
      _company.collection('deletedPeople');

  @override
  Stream<List<DeletedPerson>> watchDeletedPeople() => friendlyErrors(
    _deletedPeople.snapshots().map(
      (q) =>
          q.docs
              .map((d) => DeletedPerson.fromMap(d.id, d.data()))
              .nonNulls
              .toList()
            ..sort((a, b) => compareByName(a.name, b.name)),
    ),
  );

  @override
  Future<void> addDesignation({
    required String name,
    required UserRole access,
    required Set<Perm> perms,
  }) => guardFirestore(
    () => _designations.add(
      Designation(id: '', name: name, access: access, perms: perms).toMap(),
    ),
  );

  /// The profile fields a designation sets. The security rules check they
  /// match the designation. The pay switch from before Phase 10 goes when a
  /// profile is updated ([update]); everyone sees pay now.
  static Map<String, Object> _accessFields(
    Designation d, {
    List<String>? teamIds,
    bool update = false,
  }) => {
    'designationId': d.id,
    'role': d.access.name,
    'perms': d.toMap()['perms']!,
    if (update) 'canSeePay': FieldValue.delete(),
    if (d.access != UserRole.supervisor) 'teamIds': const <String>[],
    if (d.access == UserRole.supervisor && teamIds != null) 'teamIds': teamIds,
  };

  @override
  Future<void> updateDesignation(Designation designation) =>
      guardFirestore(() async {
        final people = await _companyUsers
            .where('designationId', isEqualTo: designation.id)
            .get();
        final batch = _db.batch()
          ..set(_designations.doc(designation.id), designation.toMap());
        for (final person in people.docs) {
          if (person.id == await _ownerPhone()) continue;
          batch.update(
            person.reference,
            _accessFields(designation, update: true),
          );
        }
        await batch.commit();
      });

  @override
  Future<void> deleteDesignation(String designationId) =>
      guardFirestore(() async {
        final people = await _companyUsers
            .where('designationId', isEqualTo: designationId)
            .limit(1)
            .get();
        if (people.docs.isNotEmpty) {
          throw const DataFailure(
            'Someone still has this designation. Give them another one on '
            'the People tab first.',
          );
        }
        await _designations.doc(designationId).delete();
      });

  String? _owner;

  Future<String> _ownerPhone() async {
    if (_owner case final owner?) return owner;
    final company = await _company.get();
    return _owner = (company.data()?['createdBy'] as String?) ?? '';
  }

  @override
  Future<void> setUpDesignations() => guardFirestore(() async {
    await _giveAccountantSet();
    final owner = await _ownerPhone();
    final people = await _companyUsers.get();
    final waiting = [
      for (final p in people.docs)
        if (p.id != owner && p.data()['designationId'] == null) p,
    ];
    if (waiting.isEmpty) return;
    final company = await _company.get();
    final names = CompanySettings.fromMap(company.data()?['settings'])
        .roleNames;
    final made = {
      UserRole.supervisor: Designation(
        id: Designation.supervisorId,
        name: names.supervisor.title,
        access: UserRole.supervisor,
      ),
      UserRole.accountant: Designation(
        id: Designation.accountantId,
        name: names.accountant.title,
        access: UserRole.accountant,
        perms: Perm.accountant,
      ),
    };
    final existing = await _designations.get();
    final batch = _db.batch();
    final needed = <UserRole>{};
    for (final p in waiting) {
      final role = UserRole.tryParse(p.data()['role']);
      // Anyone else with director access was added with a designation.
      final designation = made[role];
      if (designation == null) continue;
      needed.add(role!);
      batch.update(
        p.reference,
        _accessFields(designation, update: true)..remove('teamIds'),
      );
    }
    for (final role in needed) {
      final d = made[role]!;
      if (!existing.docs.any((doc) => doc.id == d.id)) {
        batch.set(_designations.doc(d.id), d.toMap());
      }
    }
    await batch.commit();
  });

  /// The firm's Accountant designation still has the rights it was made
  /// with (See only, or View only from before Phase 10): it gets the
  /// Accountant set, and so does everyone with it, once (decided
  /// 2026-12-13). The director can change it in Personnel as before.
  Future<void> _giveAccountantSet() async {
    final doc = await _designations.doc(Designation.accountantId).get();
    final data = doc.data();
    if (data == null || !Designation.needsAccountantSet(doc.id, data)) return;
    final designation = Designation.fromMap(doc.id, data);
    if (designation == null) return;
    await updateDesignation(designation.copyWith(perms: Perm.accountant));
  }

  Stream<List<AppUser>> _watchRole(UserRole role) => friendlyErrors(
    _companyUsers
        .where('role', isEqualTo: role.name)
        .snapshots()
        .map(
          (q) =>
              q.docs
                  .map((d) => AppUser.fromMap(d.id, plainData(d.data())))
                  .nonNulls
                  .toList()
                ..sort((a, b) => compareByName(a.name, b.name)),
        ),
  );

  @override
  Future<void> addTeam(String name) => guardFirestore(
    () => _teams.add({
      'name': name.trim(),
      'createdAt': FieldValue.serverTimestamp(),
    }),
  );

  @override
  Future<void> renameTeam(String teamId, String name) =>
      guardFirestore(() => _teams.doc(teamId).update({'name': name.trim()}));

  @override
  Future<void> setTeamLocation(String teamId, GeoPoint? location) =>
      guardFirestore(
        () => _teams.doc(teamId).update({
          'location': location?.toMap() ?? FieldValue.delete(),
        }),
      );

  @override
  Future<void> deleteTeam(String teamId) => guardFirestore(() async {
    // Refused while the team's list for this month has anyone on it. (Its
    // past lists are kept, for the attendance history.)
    final month = Month.now();
    final lists = await _company
        .collection('rosters')
        .where('teamId', isEqualTo: teamId)
        .get();
    final current = EffectiveRoster.of(
      lists.docs.map((d) => Roster.fromMap(d.data())).nonNulls,
      teamId,
      month,
    );
    if (current.empIds.isNotEmpty) {
      throw DataFailure(
        'This team still has people on its list for ${month.label}. Take '
        'them off the list first.',
      );
    }
    // Filtered here rather than in the query so no extra index is needed.
    final people = await _companyUsers.get();
    final batch = _db.batch()..delete(_teams.doc(teamId));
    for (final person in people.docs) {
      final data = person.data();
      final teamIds = data['teamIds'];
      if (data['role'] == UserRole.supervisor.name &&
          teamIds is List &&
          teamIds.contains(teamId)) {
        batch.update(person.reference, {
          'teamIds': FieldValue.arrayRemove([teamId]),
        });
      }
    }
    await batch.commit();
  });

  /// The profile is keyed by the number, so it's ready before the person
  /// ever logs in. The rules refuse a number that's already in the app (that
  /// would be an update of someone else's profile).
  @override
  Future<void> addPerson({
    required String name,
    required String phone,
    required Designation designation,
    List<String> teamIds = const [],
  }) async {
    try {
      await (_db.batch()
            ..set(_users.doc(phone), {
              'companyId': director.companyId,
              'name': name.trim(),
              'phone': phone,
              'teamIds': const <String>[],
              ..._accessFields(designation, teamIds: teamIds),
              'active': true,
              'createdAt': FieldValue.serverTimestamp(),
            })
            // Someone deleted earlier is back: their old entries are theirs.
            ..delete(_deletedPeople.doc(phone)))
          .commit();
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') {
        throw const DataFailure(
          'This number is already used in the app, by someone in your '
          'company or another firm. Check the number.',
        );
      }
      throw DataFailure(firestoreMessage(e));
    }
  }

  @override
  Future<void> updatePerson(
    String phone, {
    required String name,
    required Designation designation,
    List<String> teamIds = const [],
    required bool active,
  }) => guardFirestore(
    () => _users.doc(phone).update({
      'name': name.trim(),
      ..._accessFields(designation, teamIds: teamIds, update: true),
      'active': active,
    }),
  );

  @override
  Future<void> setPersonActive(String phone, bool active) =>
      guardFirestore(() async {
        await _users.doc(phone).update({'active': active});
        if (!active) await _cancelRequestsOf(phone);
      });

  /// Someone leaving the firm (Phase 21): their open requests in the
  /// machinery chat are cancelled, by whoever deactivated or deleted them.
  /// Left as they are if that fails (e.g. offline): they can still be
  /// cancelled from the chat.
  Future<void> _cancelRequestsOf(String phone) async {
    try {
      final open = await _company
          .collection('chat')
          .where('kind', isEqualTo: 'request')
          .where('open', isEqualTo: true)
          .where('byPhone', isEqualTo: phone)
          .get();
      if (open.docs.isEmpty) return;
      final batch = _db.batch();
      for (final d in open.docs) {
        batch.update(d.reference, {
          'open': false,
          'cancelledBy': director.phone,
          'cancelledByName': director.name,
          'cancelledAt': FieldValue.serverTimestamp(),
        });
      }
      await batch.commit();
    } on FirebaseException {
      // See above.
    }
  }

  @override
  Future<List<MachineIssue>> machinesWith(String phone) async {
    try {
      final q = await _company
          .collection('machineIssues')
          .where('supervisorPhone', isEqualTo: phone)
          .get();
      return [
        for (final d in q.docs)
          if (MachineIssue.fromMap(d.id, plainData(d.data())) case final i?
              when i.out > 0)
            i,
      ]..sort(MachineIssue.newestFirst);
    } on FirebaseException {
      // Custom access without the register: no warning, as before.
      return const [];
    }
  }

  @override
  Future<void> deletePerson(AppUser person) => guardFirestore(
    () =>
        (_db.batch()
              ..set(_deletedPeople.doc(person.phone), {
                'name': person.name.trim().isEmpty ? person.phone : person.name,
                'phone': person.phone,
                'deletedAt': FieldValue.serverTimestamp(),
              })
              ..delete(_users.doc(person.phone)))
            .commit()
            .then((_) => _cancelRequestsOf(person.phone)),
  );

  /// Everything kept under a company, deleted before the company itself.
  static const _collections = [
    'attendance',
    'supervisorDays',
    'rosters',
    'rates',
    'aadhaar',
    'employees',
    'teams',
    'designations',
    'deletedPeople',
    'notes',
    'advances',
    'payPeriods',
    'wagePayments',
    'machineIssues',
    'machineBills',
    'machines',
    'counters',
    'chat',
    'chatPhotos',
    'machineNames',
    'expenses',
    'expenseBills',
    'expenseCategories',
    'rentals',
    'supervisorMoney',
    'pendingExpenses',
  ];

  @override
  Future<void> deleteCompany() => guardFirestore(() async {
    // From here on the rules let director access delete what is otherwise
    // never deleted (attendance, lists, employees).
    await _company.update({'closing': true});
    for (final name in _collections) {
      await _deleteAll(_company.collection(name));
    }
    final me = director.phone;
    await _deleteAll(_companyUsers, skip: me);
    await _company.delete();
    // Last, as the company is gone: the rules let anyone delete their own
    // profile then. The login screen then offers to set up a company.
    await _users.doc(me).delete();
  });

  /// Deletes every document [query] finds (but [skip]), in batches.
  Future<void> _deleteAll(
    Query<Map<String, dynamic>> query, {
    String? skip,
  }) async {
    while (true) {
      final page = await query.limit(200).get();
      final docs = [
        for (final d in page.docs)
          if (d.id != skip) d,
      ];
      if (docs.isEmpty) return;
      final batch = _db.batch();
      for (final d in docs) {
        batch.delete(d.reference);
      }
      await batch.commit();
    }
  }

  @override
  Future<void> setPersonPhoto(String phone, Uint8List? photo) => guardFirestore(
    () => _users.doc(phone).update({'photo': photoValue(photo)}),
  );

  @override
  Future<void> updateCompany({
    required String name,
    required CompanySettings settings,
  }) => guardFirestore(
    () => _company.update({'name': name.trim(), 'settings': settings.toMap()}),
  );
}
