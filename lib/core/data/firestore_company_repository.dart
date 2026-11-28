import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart' hide GeoPoint;

import '../models/app_user.dart';
import '../models/company.dart';
import '../models/geo.dart';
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
  Stream<List<AppUser>> watchAccountants() => _watchRole(UserRole.accountant);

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

  /// The profile is keyed by the number, so it's ready before the supervisor
  /// ever logs in. The rules refuse a number that's already in the app (that
  /// would be an update of someone else's profile).
  @override
  Future<void> addSupervisor({
    required String name,
    required String phone,
    required List<String> teamIds,
  }) => _addPerson(UserRole.supervisor, name, phone, teamIds);

  @override
  Future<void> addAccountant({required String name, required String phone}) =>
      _addPerson(UserRole.accountant, name, phone, const []);

  Future<void> _addPerson(
    UserRole role,
    String name,
    String phone,
    List<String> teamIds,
  ) async {
    try {
      await _users.doc(phone).set({
        'companyId': director.companyId,
        'role': role.name,
        'name': name.trim(),
        'phone': phone,
        'teamIds': teamIds,
        'active': true,
        'createdAt': FieldValue.serverTimestamp(),
      });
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
  Future<void> updateSupervisor(
    String phone, {
    required String name,
    required List<String> teamIds,
    required bool active,
  }) => guardFirestore(
    () => _users.doc(phone).update({
      'name': name.trim(),
      'teamIds': teamIds,
      'active': active,
    }),
  );

  @override
  Future<void> updateAccountant(
    String phone, {
    required String name,
    required bool active,
  }) => guardFirestore(
    () => _users.doc(phone).update({'name': name.trim(), 'active': active}),
  );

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
