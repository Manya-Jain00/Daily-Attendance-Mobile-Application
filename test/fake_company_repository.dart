import 'dart:async';
import 'dart:typed_data';

import 'package:daily_attendance/core/data/company_repository.dart';
import 'package:daily_attendance/core/models/access.dart';
import 'package:daily_attendance/core/models/app_user.dart';
import 'package:daily_attendance/core/models/company.dart';
import 'package:daily_attendance/core/models/designation.dart';
import 'package:daily_attendance/core/models/geo.dart';
import 'package:daily_attendance/core/models/machine.dart';

/// The designations most tests start with.
const supervisorDesignation = Designation(
  id: Designation.supervisorId,
  name: 'Supervisor',
  access: UserRole.supervisor,
);
const accountantDesignation = Designation(
  id: Designation.accountantId,
  name: 'Accountant',
  access: UserRole.accountant,
  perms: Perm.seeOnly,
);

/// In-memory [CompanyRepository] for tests.
class FakeCompanyRepository implements CompanyRepository {
  Company company = const Company(
    name: 'Acme',
    settings: CompanySettings.defaults,
    ownerPhone: '+919000000001',
  );
  final teams = <Team>[];

  /// Everyone who logs in, besides the director who set up the company.
  final people = <AppUser>[];

  final designations = <Designation>[
    supervisorDesignation,
    accountantDesignation,
  ];

  /// People deleted from the company.
  final deleted = <DeletedPerson>[];

  /// Set once [deleteCompany] ran.
  bool companyDeleted = false;

  /// How many times [setUpDesignations] ran.
  int setUps = 0;

  /// Employees per team id; a team with any can't be deleted.
  final employeeCounts = <String, int>{};

  final _changes = StreamController<void>.broadcast();
  var _nextId = 1;

  void _changed() => _changes.add(null);

  Stream<T> _watch<T>(T Function() read) async* {
    yield read();
    await for (final _ in _changes.stream) {
      yield read();
    }
  }

  List<AppUser> _sorted(Iterable<AppUser> list) =>
      [...list]..sort((a, b) => a.name.compareTo(b.name));

  @override
  Stream<Company> watchCompany() => _watch(() => company);

  @override
  Stream<List<Team>> watchTeams() =>
      _watch(() => [...teams]..sort((a, b) => a.name.compareTo(b.name)));

  @override
  Stream<List<AppUser>> watchSupervisors() =>
      _watch(() => _sorted(people.where((p) => p.role == UserRole.supervisor)));

  @override
  Stream<List<AppUser>> watchPeople() => _watch(() => _sorted(people));

  @override
  Stream<List<DeletedPerson>> watchDeletedPeople() =>
      _watch(() => [...deleted]..sort((a, b) => a.name.compareTo(b.name)));

  /// Issue entries, for [machinesWith].
  final machineIssues = <MachineIssue>[];

  @override
  Future<List<MachineIssue>> machinesWith(String phone) async => [
    for (final i in machineIssues)
      if (i.supervisorPhone == phone && i.out > 0) i,
  ];

  @override
  Future<void> deletePerson(AppUser person) async {
    people.removeWhere((p) => p.phone == person.phone);
    deleted
      ..removeWhere((d) => d.phone == person.phone)
      ..add(DeletedPerson(phone: person.phone, name: person.name));
    _changed();
  }

  @override
  Future<void> deleteCompany() async {
    companyDeleted = true;
    people.clear();
    teams.clear();
    designations.clear();
    deleted.clear();
    _changed();
  }

  @override
  Stream<List<Designation>> watchDesignations() =>
      _watch(() => [...designations]..sort(Designation.compareByName));

  @override
  Future<void> addDesignation({
    required String name,
    required UserRole access,
    required Set<Perm> perms,
  }) async {
    designations.add(
      Designation(
        id: 'des-${_nextId++}',
        name: name.trim(),
        access: access,
        perms: access == UserRole.accountant ? perms : const {},
      ),
    );
    _changed();
  }

  @override
  Future<void> updateDesignation(Designation designation) async {
    final i = designations.indexWhere((d) => d.id == designation.id);
    designations[i] = designation;
    for (var j = 0; j < people.length; j++) {
      if (people[j].designationId == designation.id) {
        people[j] = _copy(people[j], designation: designation);
      }
    }
    _changed();
  }

  @override
  Future<void> deleteDesignation(String designationId) async {
    if (people.any((p) => p.designationId == designationId)) {
      throw const DataFailure('Someone still has this designation.');
    }
    designations.removeWhere((d) => d.id == designationId);
    _changed();
  }

  @override
  Future<void> setUpDesignations() async => setUps++;

  @override
  Future<void> addTeam(String name) async {
    teams.add(Team(id: 'team-${_nextId++}', name: name.trim()));
    _changed();
  }

  @override
  Future<void> renameTeam(String teamId, String name) async {
    final i = teams.indexWhere((t) => t.id == teamId);
    teams[i] = Team(id: teamId, name: name.trim(), location: teams[i].location);
    _changed();
  }

  @override
  Future<void> setTeamLocation(String teamId, GeoPoint? location) async {
    final i = teams.indexWhere((t) => t.id == teamId);
    teams[i] = Team(id: teamId, name: teams[i].name, location: location);
    _changed();
  }

  @override
  Future<void> deleteTeam(String teamId) async {
    if ((employeeCounts[teamId] ?? 0) > 0) {
      throw const DataFailure(
        'This team still has employees. Move or remove them first.',
      );
    }
    teams.removeWhere((t) => t.id == teamId);
    for (var i = 0; i < people.length; i++) {
      final m = people[i];
      if (m.teamIds.contains(teamId)) {
        people[i] = _copy(
          m,
          teamIds: m.teamIds.where((id) => id != teamId).toList(),
        );
      }
    }
    _changed();
  }

  @override
  Future<void> addPerson({
    required String name,
    required String phone,
    required Designation designation,
    List<String> teamIds = const [],
  }) async {
    if (people.any((m) => m.phone == phone) || phone == company.ownerPhone) {
      throw const DataFailure('This number is already used in the app.');
    }
    deleted.removeWhere((d) => d.phone == phone);
    people.add(
      AppUser(
        phone: phone,
        companyId: 'company-1',
        role: designation.access,
        name: name.trim(),
        teamIds: designation.access == UserRole.supervisor ? teamIds : const [],
        designationId: designation.id,
        perms: designation.perms,
      ),
    );
    _changed();
  }

  @override
  Future<void> updatePerson(
    String phone, {
    required String name,
    required Designation designation,
    List<String> teamIds = const [],
    required bool active,
  }) async {
    final i = people.indexWhere((m) => m.phone == phone);
    people[i] = _copy(
      people[i],
      name: name.trim(),
      designation: designation,
      teamIds: teamIds,
      active: active,
    );
    _changed();
  }

  @override
  Future<void> setPersonActive(String phone, bool active) async {
    final i = people.indexWhere((m) => m.phone == phone);
    people[i] = _copy(people[i], active: active);
    _changed();
  }

  @override
  Future<void> updateCompany({
    required String name,
    required CompanySettings settings,
  }) async {
    company = Company(
      name: name.trim(),
      settings: settings,
      ownerPhone: company.ownerPhone,
    );
    _changed();
  }

  AppUser _copy(
    AppUser m, {
    String? name,
    List<String>? teamIds,
    bool? active,
    Designation? designation,
  }) {
    final role = designation?.access ?? m.role;
    return AppUser(
      phone: m.phone,
      companyId: m.companyId,
      role: role,
      name: name ?? m.name,
      teamIds: role == UserRole.supervisor ? (teamIds ?? m.teamIds) : const [],
      active: active ?? m.active,
      photo: m.photo,
      designationId: designation?.id ?? m.designationId,
      perms: designation?.perms ?? m.perms,
    );
  }

  @override
  Future<void> setPersonPhoto(String phone, Uint8List? photo) async {
    final i = people.indexWhere((m) => m.phone == phone);
    if (i >= 0) people[i] = people[i].withPhoto(photo);
    _changed();
  }
}
