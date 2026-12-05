import 'dart:typed_data';

/// Someone whose attendance is marked, as stored in
/// `companies/{companyId}/employees/{empId}`. Employees don't log in.
///
/// Which team someone works in is decided month by month, by the teams'
/// monthly lists (see `Roster`), not here.
///
/// The document is keyed by the Emp ID, so Firestore itself keeps Emp IDs
/// unique across the company. That's also why the Emp ID can't be changed
/// once the employee is added.
class Employee {
  const Employee({
    required this.empId,
    required this.name,
    this.designation = '',
    this.active = true,
    this.deleted = false,
    this.photo,
    this.phone = '',
    this.aadhaarLast4,
  });

  /// Upper case, e.g. `EMP-014` or `102`.
  final String empId;
  final String name;

  /// Optional, e.g. "Accountant". Empty when not given.
  final String designation;

  /// Inactive employees (people who left) are kept so their past attendance
  /// still has a name, but they're left off new attendance sheets.
  final bool active;

  /// Deleted by the director: off the staff list for good (and inactive),
  /// but kept so their past attendance still has a name, shown in red. The
  /// director can restore them.
  final bool deleted;

  /// Small JPEG of their face, so a supervisor who can't read names knows
  /// who is who. Null until the director adds one.
  final Uint8List? photo;

  /// Their own phone number, 10 digits, or empty when not given (Phase 10).
  /// Everyone in the company sees it; it's not in the Excel file.
  final String phone;

  /// The last 4 digits of their Aadhaar number, shown masked
  /// ("XXXX XXXX 1234"), or null when none is saved. The full number is
  /// kept apart (`companies/{id}/aadhaar/{empId}`), for those who edit
  /// workers only.
  final String? aadhaarLast4;

  /// "Ravi (deleted)" for someone deleted, otherwise just the name.
  String get shownName => deleted ? '$name (deleted)' : name;

  static const maxEmpIdLength = 20;

  static final _empIdPattern = RegExp(r'^[A-Z0-9][A-Z0-9-]{0,19}$');

  /// Trims and upper-cases, so "emp-1 " and "EMP-1" are the same ID.
  static String normalizeEmpId(String value) => value.trim().toUpperCase();

  /// Letters, digits and dashes, starting with a letter or digit. Checked
  /// after [normalizeEmpId]. (The security rules check the same pattern.)
  static bool isValidEmpId(String value) => _empIdPattern.hasMatch(value);

  /// Returns null when a required field is missing, so a bad record can't
  /// crash the app.
  static Employee? fromMap(String id, Map<String, dynamic> data) {
    final name = data['name'];
    if (name is! String) return null;
    final designation = data['designation'];
    return Employee(
      empId: id,
      name: name,
      designation: designation is String ? designation : '',
      active: data['active'] != false && data['deleted'] != true,
      deleted: data['deleted'] == true,
      photo: data['photo'] is Uint8List ? data['photo'] as Uint8List : null,
      phone: data['phone'] is String ? data['phone'] as String : '',
      aadhaarLast4: data['aadhaarLast4'] is String
          ? data['aadhaarLast4'] as String
          : null,
    );
  }

  /// The same employee with [photo] (null removes it).
  Employee withPhoto(Uint8List? photo) => copyWith(photo: () => photo);

  /// Nullable fields are given as functions, so they can be set to null.
  Employee copyWith({
    String? name,
    String? designation,
    bool? active,
    bool? deleted,
    Uint8List? Function()? photo,
    String? phone,
    String? Function()? aadhaarLast4,
  }) => Employee(
    empId: empId,
    name: name ?? this.name,
    designation: designation ?? this.designation,
    active: active ?? this.active,
    deleted: deleted ?? this.deleted,
    photo: photo == null ? this.photo : photo(),
    phone: phone ?? this.phone,
    aadhaarLast4: aadhaarLast4 == null ? this.aadhaarLast4 : aadhaarLast4(),
  );

  /// Orders like a paper register: by Emp ID, with numbers in number order
  /// (so `EMP-9` comes before `EMP-10`).
  static int compareByEmpId(Employee a, Employee b) =>
      compareNatural(a.empId, b.empId);
}

final _chunk = RegExp(r'\d+|\D+');

/// Compares text with runs of digits compared as numbers.
int compareNatural(String a, String b) {
  final left = _chunk.allMatches(a.toLowerCase()).map((m) => m[0]!).toList();
  final right = _chunk.allMatches(b.toLowerCase()).map((m) => m[0]!).toList();
  for (var i = 0; i < left.length && i < right.length; i++) {
    final x = left[i];
    final y = right[i];
    final xn = int.tryParse(x);
    final yn = int.tryParse(y);
    final order = xn != null && yn != null ? xn.compareTo(yn) : x.compareTo(y);
    if (order != 0) return order;
  }
  final byLength = left.length.compareTo(right.length);
  return byLength != 0 ? byLength : a.compareTo(b);
}
