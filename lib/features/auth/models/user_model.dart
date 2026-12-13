import 'dart:convert';

// Gene - Dec, 13, 2026: store v14 numericUserId and active teams summary on UserModel
import '../../teams/models/team_models.dart';

/// Technician user profile model.
class UserModel {
  final int id;
  final int? numericUserId;
  final String username;
  final String fname;
  final String lname;
  final String email;
  final int accessLevelId;
  final bool active;
  final List<String> menus;
  final String contactNumber;
  final String address;
  final List<UserTeamSummary> teams;

  /*
  UserModel({
    required this.id,
    required this.username,
    this.fname = '',
    this.lname = '',
    this.email = '',
    this.accessLevelId = 1,
    this.active = true,
    this.menus = const [],
    this.contactNumber = '',
    this.address = '',
  });
  */
  UserModel({
    required this.id,
    this.numericUserId,
    required this.username,
    this.fname = '',
    this.lname = '',
    this.email = '',
    this.accessLevelId = 1,
    this.active = true,
    this.menus = const [],
    this.contactNumber = '',
    this.address = '',
    this.teams = const [],
  });

  int get effectiveNumericUserId =>
      (numericUserId != null && numericUserId! > 0) ? numericUserId! : id;

  UserModel copyWith({
    int? id,
    int? numericUserId,
    String? username,
    String? fname,
    String? lname,
    String? email,
    int? accessLevelId,
    bool? active,
    List<String>? menus,
    String? contactNumber,
    String? address,
    List<UserTeamSummary>? teams,
  }) =>
      UserModel(
        id: id ?? this.id,
        numericUserId: numericUserId ?? this.numericUserId,
        username: username ?? this.username,
        fname: fname ?? this.fname,
        lname: lname ?? this.lname,
        email: email ?? this.email,
        accessLevelId: accessLevelId ?? this.accessLevelId,
        active: active ?? this.active,
        menus: menus ?? this.menus,
        contactNumber: contactNumber ?? this.contactNumber,
        address: address ?? this.address,
        teams: teams ?? this.teams,
      );

  String get fullName {
    final name = '$fname $lname'.trim();
    return name.isNotEmpty ? name : username;
  }

  /// Initials for the profile avatar. The API has no avatar field, so the
  /// technician's initials stand in for a photo.
  String get initials {
    final first = fname.trim();
    final last = lname.trim();
    if (first.isEmpty && last.isEmpty) {
      final u = username.trim();
      return u.isEmpty ? '?' : u[0].toUpperCase();
    }
    final buffer = StringBuffer();
    if (first.isNotEmpty) buffer.write(first[0].toUpperCase());
    if (last.isNotEmpty) buffer.write(last[0].toUpperCase());
    return buffer.toString();
  }

/*
  factory UserModel.fromJson(Map<String, dynamic> json) {
    return UserModel(
      id: json['id'] is int
          ? json['id']
          : int.tryParse(json['id']?.toString() ?? '0') ?? 0,
      username: json['username']?.toString() ??
          json['fname']?.toString() ??
          'Technician',
      fname: json['fname']?.toString() ?? json['firstName']?.toString() ?? '',
      lname: json['lname']?.toString() ?? json['lastName']?.toString() ?? '',
      email: json['email']?.toString() ??
          json['userEmail']?.toString() ??
          json['applicantEmailAddress']?.toString() ??
          '',
      accessLevelId: json['accesslevel_id'] is int
          ? json['accesslevel_id']
          : json['accessLevelId'] is int
              ? json['accessLevelId']
              : int.tryParse(json['accesslevel_id']?.toString() ?? '1') ?? 1,
      active: json['active'] == null ||
          json['active'] == true ||
          json['active'].toString() == 'true',
      menus: json['menus'] is List
          ? (json['menus'] as List).map((e) => e.toString()).toList()
          : [],
      contactNumber: json['contactnumber']?.toString() ??
          json['contactNumber']?.toString() ??
          '',
      address: json['address']?.toString() ?? '',
    );
    // NOTE: `password` is deliberately not read. GET /api/Users/{id} returns it
    // in plaintext; it must never enter the model or the stored session.
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'username': username,
      'fname': fname,
      'lname': lname,
      'email': email,
      'accesslevel_id': accessLevelId,
      'active': active,
      'menus': menus,
      'contactnumber': contactNumber,
      'address': address,
    };
  }
*/
  // Gene - Dec, 13, 2026: parse and persist numericUserId and auth teams without storing password
  factory UserModel.fromJson(Map<String, dynamic> json) {
    final parsedId = json['id'] is int
        ? json['id'] as int
        : int.tryParse(json['id']?.toString() ?? '0') ?? 0;
    final rawNumeric = json['numericUserId'] ??
        json['numeric_user_id'] ??
        (json['powersync'] is Map
            ? (json['powersync'] as Map)['numericUserId']
            : null);
    final parsedNumeric = rawNumeric is int
        ? rawNumeric
        : int.tryParse(rawNumeric?.toString() ?? '');
    final rawTeams = json['teams'];
    final parsedTeams = <UserTeamSummary>[
      if (rawTeams is List)
        for (final t in rawTeams)
          if (t is Map<String, dynamic>)
            UserTeamSummary.fromJson(t)
          else if (t is Map)
            UserTeamSummary.fromJson(Map<String, dynamic>.from(t)),
    ];
    return UserModel(
      id: parsedId > 0 ? parsedId : (parsedNumeric ?? 0),
      numericUserId: (parsedNumeric != null && parsedNumeric > 0)
          ? parsedNumeric
          : (parsedId > 0 ? parsedId : null),
      username: json['username']?.toString() ??
          json['fname']?.toString() ??
          'Technician',
      fname: json['fname']?.toString() ?? json['firstName']?.toString() ?? '',
      lname: json['lname']?.toString() ?? json['lastName']?.toString() ?? '',
      email: json['email']?.toString() ??
          json['userEmail']?.toString() ??
          json['applicantEmailAddress']?.toString() ??
          '',
      accessLevelId: json['accesslevel_id'] is int
          ? json['accesslevel_id']
          : json['accessLevelId'] is int
              ? json['accessLevelId']
              : int.tryParse(json['accesslevel_id']?.toString() ?? '1') ?? 1,
      active: json['active'] == null ||
          json['active'] == true ||
          json['active'] == 1 ||
          json['active'].toString() == '1' ||
          json['active'].toString() == 'true',
      menus: json['menus'] is List
          ? (json['menus'] as List).map((e) => e.toString()).toList()
          : [],
      contactNumber: json['contactnumber']?.toString() ??
          json['contactNumber']?.toString() ??
          '',
      address: json['address']?.toString() ?? '',
      teams: parsedTeams,
    );
    // NOTE: `password` is deliberately not read. GET /api/Users/{id} returns it
    // in plaintext; it must never enter the model or the stored session.
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      if (effectiveNumericUserId > 0) 'numericUserId': effectiveNumericUserId,
      'username': username,
      'fname': fname,
      'lname': lname,
      'email': email,
      'accesslevel_id': accessLevelId,
      'active': active,
      'menus': menus,
      'contactnumber': contactNumber,
      'address': address,
      if (teams.isNotEmpty) 'teams': [for (final t in teams) t.toJson()],
    };
  }

  String toRawJson() => json.encode(toJson());

  factory UserModel.fromRawJson(String str) =>
      UserModel.fromJson(json.decode(str) as Map<String, dynamic>);
}
