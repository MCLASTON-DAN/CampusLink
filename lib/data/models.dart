// Plain data models. Each has fromMap/toMap so the same classes work for
// Supabase rows and for the local JSON store used in demo mode.

import 'community_models.dart';

DateTime _dt(dynamic v) =>
    v == null ? DateTime.now() : (v is DateTime ? v : DateTime.parse(v.toString()));

List<String> _strList(dynamic v) =>
    v == null ? const [] : List<String>.from((v as List).map((e) => e.toString()));

enum UserRole { student, staff, admin, superAdmin }

extension UserRoleX on UserRole {
  /// The word stored in the database ("super_admin" has an underscore).
  String get dbName => this == UserRole.superAdmin ? 'super_admin' : name;
  static UserRole parse(String? v) {
    if (v == 'super_admin') return UserRole.superAdmin;
    return UserRole.values.firstWhere((r) => r.name == v, orElse: () => UserRole.student);
  }
}

class Profile {
  final String id;
  final String fullName;
  final String? studentNumber;
  final String? programme;
  final int? yearOfStudy;
  final String? faculty;
  final UserRole role;
  final bool isTutor;
  final List<String> tutorSubjects;
  final bool isBuddyMentor;
  final bool tutorVerified; // earned from reviews, never set by hand
  final String? officeTitle; // e.g. "Minister of ICT" while in office
  final String? officeName; // e.g. "Guild Office"
  final String? badge; // 'red' | 'green' | 'purple' | 'blue' | null
  final String? username; // @handle, unique; changeable once every 30 days
  final String? avatarPath; // file in the "avatars" bucket, or a data: URI in demo mode
  final String? statusText; // short "how I'm feeling" note
  final DateTime? statusUntil; // null = stays until removed
  final String? displayName; // nickname shown to others ("Dan"); fullName stays for offices
  final DateTime? onboardedAt; // finished the first sign-in setup
  final List<String> interests; // topics they follow
  final bool showStudies; // show programme and year to other students
  final String accountType; // 'student' | 'guest' (joined with an invite link)
  final String accessLevel; // guests: 'visitor' (read only) | 'member'
  final DateTime? accessUntil; // guests: when access ends (null = no end)
  final DateTime? closingAt; // asked to close the account: data goes on this date
  /// Separate staff powers (0035): 'moderate', 'directory', 'announce'.
  /// The old all-in-one staff role and the super admin have all three.
  final Set<String> powers;

  /// What other people see: the nickname if set.
  String get shownName => (displayName ?? '').trim().isNotEmpty ? displayName! : fullName;
  bool get isGuest => accountType == 'guest';
  bool get isVisitor => isGuest && accessLevel == 'visitor';
  bool get isClosing => closingAt != null;

  /// The status, or null once its time is up.
  String? get liveStatus =>
      statusText == null || statusText!.trim().isEmpty || (statusUntil != null && statusUntil!.isBefore(DateTime.now()))
          ? null
          : statusText;

  const Profile({
    required this.id,
    required this.fullName,
    this.studentNumber,
    this.programme,
    this.yearOfStudy,
    this.faculty,
    this.role = UserRole.student,
    this.isTutor = false,
    this.tutorSubjects = const [],
    this.isBuddyMentor = false,
    this.tutorVerified = false,
    this.officeTitle,
    this.officeName,
    this.badge,
    this.avatarPath,
    this.statusText,
    this.statusUntil,
    this.username,
    this.displayName,
    this.onboardedAt,
    this.interests = const [],
    this.showStudies = true,
    this.accountType = 'student',
    this.accessLevel = 'member',
    this.accessUntil,
    this.closingAt,
    this.powers = const {},
  });

  /// Any staff power at all (for read-only staff screens like the dashboard).
  bool get isStaff => role != UserRole.student || powers.isNotEmpty;

  /// The old all-in-one staff role (staff, admin) or the super admin.
  bool get isFullStaff => role != UserRole.student;

  /// One exact staff power. The database checks the same rule (has_power).
  bool hasPower(String power) => isFullStaff || powers.contains(power);
  bool get canModerate => hasPower('moderate');
  bool get canEditDirectory => hasPower('directory');
  bool get canAnnounce => hasPower('announce');
  bool get isSuperAdmin => role == UserRole.superAdmin;
  bool get isFirstYear => yearOfStudy == 1;

  Profile copyWith({
    String? fullName,
    String? studentNumber,
    String? programme,
    int? yearOfStudy,
    String? faculty,
    UserRole? role,
    bool? isTutor,
    List<String>? tutorSubjects,
    bool? isBuddyMentor,
    bool? tutorVerified,
    String? officeTitle,
    String? officeName,
    String? badge,
    String? avatarPath,
    String? username,
    String? statusText,
    DateTime? statusUntil,
    bool clearStatus = false,
    String? displayName,
    DateTime? onboardedAt,
    List<String>? interests,
    bool? showStudies,
  }) =>
      Profile(
        id: id,
        fullName: fullName ?? this.fullName,
        studentNumber: studentNumber ?? this.studentNumber,
        programme: programme ?? this.programme,
        yearOfStudy: yearOfStudy ?? this.yearOfStudy,
        faculty: faculty ?? this.faculty,
        role: role ?? this.role,
        isTutor: isTutor ?? this.isTutor,
        tutorSubjects: tutorSubjects ?? this.tutorSubjects,
        isBuddyMentor: isBuddyMentor ?? this.isBuddyMentor,
        tutorVerified: tutorVerified ?? this.tutorVerified,
        officeTitle: officeTitle ?? this.officeTitle,
        officeName: officeName ?? this.officeName,
        badge: badge ?? this.badge,
        avatarPath: avatarPath ?? this.avatarPath,
        username: username ?? this.username,
        statusText: clearStatus ? null : (statusText ?? this.statusText),
        statusUntil: clearStatus ? null : (statusUntil ?? this.statusUntil),
        displayName: displayName ?? this.displayName,
        onboardedAt: onboardedAt ?? this.onboardedAt,
        interests: interests ?? this.interests,
        showStudies: showStudies ?? this.showStudies,
        accountType: accountType,
        accessLevel: accessLevel,
        accessUntil: accessUntil,
        closingAt: closingAt,
        powers: powers,
      );

  factory Profile.fromMap(Map<String, dynamic> m) => Profile(
        id: m['id'],
        fullName: m['full_name'] ?? '',
        studentNumber: m['student_number'],
        programme: m['programme'],
        yearOfStudy: m['year_of_study'],
        faculty: m['faculty'],
        role: UserRoleX.parse(m['role']),
        isTutor: m['is_tutor'] ?? false,
        tutorSubjects: _strList(m['tutor_subjects']),
        isBuddyMentor: m['is_buddy_mentor'] ?? false,
        tutorVerified: m['tutor_verified'] ?? false,
        officeTitle: m['office_title'],
        officeName: m['office_name'],
        badge: m['badge'],
        avatarPath: m['avatar_path'],
        username: m['username'],
        statusText: m['status_text'],
        statusUntil: m['status_until'] == null ? null : DateTime.parse(m['status_until'].toString()),
        displayName: m['display_name'],
        onboardedAt: m['onboarded_at'] == null ? null : DateTime.tryParse(m['onboarded_at'].toString()),
        interests: _strList(m['interests']),
        showStudies: m['show_studies'] ?? true,
        accountType: m['account_type'] ?? 'student',
        accessLevel: m['access_level'] ?? 'member',
        accessUntil: m['access_until'] == null ? null : DateTime.tryParse(m['access_until'].toString()),
        closingAt: m['closing_at'] == null ? null : DateTime.tryParse(m['closing_at'].toString()),
        powers: _strList(m['powers']).toSet(),
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'full_name': fullName,
        'student_number': studentNumber,
        'programme': programme,
        'year_of_study': yearOfStudy,
        'faculty': faculty,
        'role': role.dbName,
        'is_tutor': isTutor,
        'tutor_subjects': tutorSubjects,
        'is_buddy_mentor': isBuddyMentor,
        'tutor_verified': tutorVerified,
        'office_title': officeTitle,
        'office_name': officeName,
        'badge': badge,
        'avatar_path': avatarPath,
        'username': username,
        'status_text': statusText,
        'status_until': statusUntil?.toIso8601String(),
        'display_name': displayName,
        'onboarded_at': onboardedAt?.toIso8601String(),
        'interests': interests,
        'show_studies': showStudies,
        'powers': powers.toList(),
        'account_type': accountType,
        'access_level': accessLevel,
        'access_until': accessUntil?.toIso8601String(),
        'closing_at': closingAt?.toIso8601String(),
      };
}

/// One message from the anonymous feedback form (no name is stored anywhere).
class FeedbackNote {
  final String topic, message;
  final String? sentiment;
  final DateTime createdAt;
  const FeedbackNote({required this.topic, required this.message, this.sentiment, required this.createdAt});
  factory FeedbackNote.fromMap(Map<String, dynamic> m) => FeedbackNote(
      topic: m['topic'] ?? 'Other', message: m['message'] ?? '', sentiment: m['sentiment'], createdAt: _dt(m['created_at']));
}

class Announcement {
  final String id;
  final String title;
  final String body;
  final String category;
  final String audience;
  final bool isPinned;
  final DateTime createdAt;
  final String? authorId;
  final DateTime? editedAt;
  final DateTime? retractedAt;
  final String? retractReason;
  bool get isRetracted => retractedAt != null;

  /// Same rule as announcement_is_for() in 0038: a year, faculty or programme
  /// the person has not filled in counts as a match, so nobody misses out.
  bool isFor(Profile? u) {
    final parts = audience.split(':');
    if (u == null || parts.length != 2) return true;
    final mine = switch (parts[0]) {
      'year' => u.yearOfStudy?.toString(),
      'faculty' => u.faculty,
      'programme' => u.programme,
      _ => null,
    };
    return mine == null || mine.trim().isEmpty || mine.toLowerCase() == parts[1].toLowerCase();
  }

  const Announcement({
    required this.id,
    required this.title,
    required this.body,
    this.category = 'general',
    this.audience = 'all',
    this.isPinned = false,
    required this.createdAt,
    this.authorId,
    this.editedAt,
    this.retractedAt,
    this.retractReason,
  });

  factory Announcement.fromMap(Map<String, dynamic> m) => Announcement(
        id: m['id'],
        title: m['title'],
        body: m['body'],
        category: m['category'] ?? 'general',
        audience: m['audience'] ?? 'all',
        isPinned: m['is_pinned'] ?? false,
        createdAt: _dt(m['created_at']),
        authorId: m['author_id'],
        editedAt: m['edited_at'] == null ? null : DateTime.parse(m['edited_at'].toString()).toLocal(),
        retractedAt: m['retracted_at'] == null ? null : DateTime.parse(m['retracted_at'].toString()).toLocal(),
        retractReason: m['retract_reason'],
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        'body': body,
        'category': category,
        'audience': audience,
        'is_pinned': isPinned,
        'created_at': createdAt.toIso8601String(),
      };
}

class HelpOffice {
  final String id;
  final String name;
  final String description;
  final String category;
  final String location;
  final String? building;
  final String? contactEmail;
  final String? contactPhone;
  final String? openHours; // plain text, e.g. "Mon–Fri 8:00–17:00"
  final List<String> keywords;

  // Real, administration-confirmed details (empty until entered):
  /// The problems this office handles; a request picks one (or 'Other').
  final List<String> topics;
  final List<String> whatWeDo;
  final List<String> whatWeDont;
  final List<String> bring; // what you must bring to be served
  final List<Map<String, dynamic>> hours; // [{"days":[1,2,3,4,5],"open":"08:00","close":"17:00"}]
  final String? directions; // step by step from the main entrance
  final String? source; // which document or person confirmed this
  final DateTime? lastVerifiedAt;
  final String? campusId;
  final double? lat;
  final double? lng;

  /// Private office (e.g. Counselling): even the super admin can't read its requests.
  final bool confidential;

  const HelpOffice({
    required this.id,
    required this.name,
    required this.description,
    required this.category,
    required this.location,
    this.building,
    this.contactEmail,
    this.contactPhone,
    this.openHours,
    this.keywords = const [],
    this.topics = const [],
    this.whatWeDo = const [],
    this.whatWeDont = const [],
    this.bring = const [],
    this.hours = const [],
    this.directions,
    this.source,
    this.lastVerifiedAt,
    this.campusId,
    this.lat,
    this.lng,
    this.confidential = false,
  });

  bool get hasLocation => lat != null && lng != null;
  bool get isVerified => lastVerifiedAt != null;

  HelpOffice copyWith({
    String? description,
    String? location,
    String? openHours,
    List<String>? topics,
    List<String>? whatWeDo,
    List<String>? whatWeDont,
    List<String>? bring,
    List<Map<String, dynamic>>? hours,
    String? directions,
    String? source,
    String? campusId,
    double? lat,
    double? lng,
    bool? confidential,
    DateTime? lastVerifiedAt,
  }) =>
      HelpOffice(
        id: id,
        name: name,
        description: description ?? this.description,
        category: category,
        location: location ?? this.location,
        building: building,
        contactEmail: contactEmail,
        contactPhone: contactPhone,
        openHours: openHours ?? this.openHours,
        keywords: keywords,
        topics: topics ?? this.topics,
        whatWeDo: whatWeDo ?? this.whatWeDo,
        whatWeDont: whatWeDont ?? this.whatWeDont,
        bring: bring ?? this.bring,
        hours: hours ?? this.hours,
        directions: directions ?? this.directions,
        source: source ?? this.source,
        lastVerifiedAt: lastVerifiedAt ?? this.lastVerifiedAt,
        campusId: campusId ?? this.campusId,
        lat: lat ?? this.lat,
        lng: lng ?? this.lng,
        confidential: confidential ?? this.confidential,
      );

  factory HelpOffice.fromMap(Map<String, dynamic> m) => HelpOffice(
        id: m['id'],
        name: m['name'],
        description: m['description'] ?? '',
        category: m['category'] ?? 'academic',
        location: m['location'] ?? '',
        building: m['building'],
        contactEmail: m['contact_email'],
        contactPhone: m['contact_phone'],
        openHours: m['open_hours'],
        keywords: _strList(m['keywords']),
        topics: _strList(m['topics']),
        whatWeDo: _strList(m['what_we_do']),
        whatWeDont: _strList(m['what_we_dont']),
        bring: _strList(m['bring']),
        hours: ((m['hours'] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e)).toList(),
        directions: m['directions'],
        source: m['source'],
        lastVerifiedAt: m['last_verified_at'] == null ? null : _dt(m['last_verified_at']),
        campusId: m['campus_id'],
        lat: (m['lat'] as num?)?.toDouble(),
        lng: (m['lng'] as num?)?.toDouble(),
        confidential: m['confidential'] == true,
      );

  Map<String, dynamic> toMap() => {
        'confidential': confidential,
        'id': id,
        'name': name,
        'description': description,
        'category': category,
        'location': location,
        'building': building,
        'contact_email': contactEmail,
        'contact_phone': contactPhone,
        'open_hours': openHours,
        'keywords': keywords,
        'topics': topics,
        'what_we_do': whatWeDo,
        'what_we_dont': whatWeDont,
        'bring': bring,
        'hours': hours,
        'directions': directions,
        'source': source,
        'last_verified_at': lastVerifiedAt?.toIso8601String(),
        'campus_id': campusId,
        'lat': lat,
        'lng': lng,
      };
}

enum RequestStatus { open, inProgress, resolved, closed }

extension RequestStatusX on RequestStatus {
  String get db => switch (this) {
        RequestStatus.open => 'open',
        RequestStatus.inProgress => 'in_progress',
        RequestStatus.resolved => 'resolved',
        RequestStatus.closed => 'closed',
      };
  String get label => switch (this) {
        RequestStatus.open => 'Open',
        RequestStatus.inProgress => 'In progress',
        RequestStatus.resolved => 'Resolved',
        RequestStatus.closed => 'Closed',
      };
  static RequestStatus parse(String? s) =>
      RequestStatus.values.firstWhere((v) => v.db == s, orElse: () => RequestStatus.open);
}

class HelpRequest {
  final String id;
  final String studentId;
  final String? officeId;
  final String title;
  final String description;
  final RequestStatus status;
  final String priority;

  /// One of the office's topics, or 'Other'. Groups similar problems.
  final String? topic;
  final DateTime createdAt;
  final DateTime updatedAt;

  const HelpRequest({
    required this.id,
    required this.studentId,
    this.officeId,
    required this.title,
    required this.description,
    this.status = RequestStatus.open,
    this.priority = 'normal',
    this.topic,
    required this.createdAt,
    required this.updatedAt,
  });

  HelpRequest copyWith({RequestStatus? status, DateTime? updatedAt}) => HelpRequest(
        id: id,
        studentId: studentId,
        officeId: officeId,
        title: title,
        description: description,
        status: status ?? this.status,
        priority: priority,
        topic: topic,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
      );

  factory HelpRequest.fromMap(Map<String, dynamic> m) => HelpRequest(
        id: m['id'],
        studentId: m['student_id'],
        officeId: m['office_id'],
        title: m['title'],
        description: m['description'],
        status: RequestStatusX.parse(m['status']),
        priority: m['priority'] ?? 'normal',
        topic: m['topic'],
        createdAt: _dt(m['created_at']),
        updatedAt: _dt(m['updated_at']),
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'student_id': studentId,
        'office_id': officeId,
        'title': title,
        'description': description,
        'status': status.db,
        'priority': priority,
        if (topic != null) 'topic': topic,
        'created_at': createdAt.toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
      };
}

class RequestUpdate {
  final String id;
  final String requestId;
  final String? authorId;
  final String message;
  final String? newStatus;
  final DateTime createdAt;

  const RequestUpdate({
    required this.id,
    required this.requestId,
    this.authorId,
    required this.message,
    this.newStatus,
    required this.createdAt,
  });

  factory RequestUpdate.fromMap(Map<String, dynamic> m) => RequestUpdate(
        id: m['id'],
        requestId: m['request_id'],
        authorId: m['author_id'],
        message: m['message'],
        newStatus: m['new_status'],
        createdAt: _dt(m['created_at']),
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'request_id': requestId,
        'author_id': authorId,
        'message': message,
        'new_status': newStatus,
        'created_at': createdAt.toIso8601String(),
      };
}

class StudyGroup {
  final String id;
  final String name;
  final String courseCode;
  final String description;
  final String? meetingTime;
  final String? location;
  final String? ownerId;
  final int maxMembers;
  final List<String> memberIds;

  /// The live database sends only the number of members and whether I am one,
  /// never the whole list (0038). Null in demo mode: then [memberIds] is used.
  final int? memberCount;
  final bool? joined;
  int get members => memberCount ?? memberIds.length;
  bool get isFull => members >= maxMembers;
  bool hasMember(String? userId) => joined ?? (userId != null && memberIds.contains(userId));

  /// 'open' (anyone joins) or 'invite' (ask, the owner approves).
  final String privacy;
  bool get inviteOnly => privacy == 'invite';

  const StudyGroup({
    required this.id,
    required this.name,
    required this.courseCode,
    this.description = '',
    this.meetingTime,
    this.location,
    this.ownerId,
    this.maxMembers = 12,
    this.memberIds = const [],
    this.privacy = 'open',
    this.memberCount,
    this.joined,
  });

  StudyGroup copyWith({List<String>? memberIds}) => StudyGroup(
        id: id,
        name: name,
        courseCode: courseCode,
        description: description,
        meetingTime: meetingTime,
        location: location,
        ownerId: ownerId,
        maxMembers: maxMembers,
        memberIds: memberIds ?? this.memberIds,
        privacy: privacy,
        memberCount: memberCount,
        joined: joined,
      );

  factory StudyGroup.fromMap(Map<String, dynamic> m) => StudyGroup(
        id: m['id'],
        name: m['name'],
        courseCode: m['course_code'],
        description: m['description'] ?? '',
        meetingTime: m['meeting_time'],
        location: m['location'],
        ownerId: m['owner_id'],
        maxMembers: m['max_members'] ?? 12,
        memberIds: _strList(m['member_ids']),
        privacy: m['privacy'] ?? 'open',
        memberCount: (m['member_count'] as num?)?.toInt(),
        joined: m['joined'] as bool?,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'course_code': courseCode,
        'description': description,
        'meeting_time': meetingTime,
        'location': location,
        'owner_id': ownerId,
        'max_members': maxMembers,
        'privacy': privacy,
        'member_ids': memberIds,
      };
}

class PulsePoll {
  final String id;
  final String question;
  final List<String> options;
  final List<int> counts;

  /// What I chose. Known only on this phone right after voting (and in demo
  /// mode): the live database keeps no link between a person and an answer.
  final int? myVote;
  final bool _voted;
  bool get voted => _voted || myVote != null;
  final bool isActive;

  const PulsePoll({
    required this.id,
    required this.question,
    required this.options,
    required this.counts,
    this.myVote,
    bool voted = false,
    this.isActive = true,
  }) : _voted = voted;

  int get total => counts.fold(0, (a, b) => a + b);

  PulsePoll copyWith({List<int>? counts, int? myVote}) => PulsePoll(
        id: id,
        question: question,
        options: options,
        counts: counts ?? this.counts,
        myVote: myVote ?? this.myVote,
        voted: _voted,
        isActive: isActive,
      );

  factory PulsePoll.fromMap(Map<String, dynamic> m) {
    final opts = _strList(m['options']);
    return PulsePoll(
      id: m['id'],
      question: m['question'],
      options: opts,
      counts: m['counts'] == null
          ? List.filled(opts.length, 0)
          : List<int>.from((m['counts'] as List).map((e) => (e as num).toInt())),
      myVote: m['my_vote'],
      voted: m['voted'] == true,
      isActive: m['is_active'] ?? true,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'question': question,
        'options': options,
        'counts': counts,
        'my_vote': myVote,
        'is_active': isActive,
      };
}

class BuddyPair {
  final String id;
  final String menteeId;
  final String? mentorId;
  final String status; // waiting | matched | ended
  final DateTime createdAt;

  /// The other person in the pair, and the private chat for the two of them.
  final bool iAmMentor;
  final String? otherName, otherProgramme, chatId;
  final int? otherYear;
  bool get isMatched => status == 'matched';

  const BuddyPair({
    required this.id,
    required this.menteeId,
    this.mentorId,
    this.status = 'waiting',
    required this.createdAt,
    this.iAmMentor = false,
    this.otherName,
    this.otherProgramme,
    this.otherYear,
    this.chatId,
  });

  factory BuddyPair.fromMap(Map<String, dynamic> m) => BuddyPair(
        id: m['id'],
        menteeId: m['mentee_id'] ?? '',
        mentorId: m['mentor_id'],
        status: m['status'] ?? 'waiting',
        createdAt: _dt(m['created_at']),
        iAmMentor: m['i_am_mentor'] == true,
        otherName: m['other_name'],
        otherProgramme: m['other_programme'],
        otherYear: (m['other_year'] as num?)?.toInt(),
        chatId: m['group_id'],
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'mentee_id': menteeId,
        'mentor_id': mentorId,
        'status': status,
        'created_at': createdAt.toIso8601String(),
        'i_am_mentor': iAmMentor,
        'other_name': otherName,
        'other_programme': otherProgramme,
        'other_year': otherYear,
        'group_id': chatId,
      };
}

class CampusEvent {
  final String id;
  final String title;
  final String description;
  final DateTime startsAt;
  final DateTime? endsAt;
  final String? location;
  final String? organiser;

  final String? publisherId;
  final String publisherName;
  /// Office kind (administration, guild, press). Null when unknown: no badge.
  final String? publisherKind;
  final String? createdBy;
  final String? topic; // what the event is about
  final String? impact; // how students benefit
  final String? onlineUrl; // meeting link
  final String? coverPath; // full picture address
  final String status; // draft | published | removed
  final String majorStatus; // none | requested | approved | rejected
  final String? majorReason;
  final List<EventSpeaker> speakers;
  final int likes;
  final int comments;
  final bool likedByMe;

  /// Set when the organiser changed the title, text, time or place.
  final DateTime? editedAt;

  /// Set when the event was cancelled; [cancelReason] says why (shown to all).
  final DateTime? cancelledAt;
  final String? cancelReason;
  bool get isCancelled => cancelledAt != null;

  const CampusEvent({
    required this.id,
    required this.title,
    this.description = '',
    required this.startsAt,
    this.endsAt,
    this.location,
    this.organiser,
    this.publisherId,
    this.publisherName = '',
    this.publisherKind,
    this.createdBy,
    this.topic,
    this.impact,
    this.onlineUrl,
    this.coverPath,
    this.status = 'published',
    this.majorStatus = 'none',
    this.majorReason,
    this.speakers = const [],
    this.likes = 0,
    this.comments = 0,
    this.likedByMe = false,
    this.editedAt,
    this.cancelledAt,
    this.cancelReason,
  });

  String? get badge => badgeForKind(publisherKind);
  bool get isMajor => majorStatus == 'approved';

  /// Home screen pop-up window: from 24 hours before the start until it ends.
  bool isFeaturedAt(DateTime now) {
    if (!isMajor || status != 'published') return false;
    final end = endsAt ?? startsAt.add(const Duration(hours: 3));
    return !now.isBefore(startsAt.subtract(const Duration(hours: 24))) && now.isBefore(end);
  }

  CampusEvent copyWith({
    String? title,
    String? description,
    DateTime? startsAt,
    String? location,
    String? majorStatus,
    List<EventSpeaker>? speakers,
    int? likes,
    int? comments,
    bool? likedByMe,
    String? status,
  }) =>
      CampusEvent(
        id: id,
        title: title ?? this.title,
        description: description ?? this.description,
        startsAt: startsAt ?? this.startsAt,
        // Moving the start keeps the same length.
        endsAt: startsAt == null || endsAt == null ? endsAt : startsAt.add(endsAt!.difference(this.startsAt)),
        location: location ?? this.location,
        organiser: organiser,
        publisherId: publisherId,
        publisherName: publisherName,
        publisherKind: publisherKind,
        createdBy: createdBy,
        topic: topic,
        impact: impact,
        onlineUrl: onlineUrl,
        coverPath: coverPath,
        status: status ?? this.status,
        majorStatus: majorStatus ?? this.majorStatus,
        majorReason: majorReason,
        speakers: speakers ?? this.speakers,
        likes: likes ?? this.likes,
        comments: comments ?? this.comments,
        likedByMe: likedByMe ?? this.likedByMe,
        editedAt: editedAt,
        cancelledAt: cancelledAt,
        cancelReason: cancelReason,
      );

  factory CampusEvent.fromMap(Map<String, dynamic> m) => CampusEvent(
        id: m['id'],
        title: m['title'],
        description: m['description'] ?? '',
        startsAt: _dt(m['starts_at']),
        endsAt: m['ends_at'] == null ? null : _dt(m['ends_at']),
        location: m['location'],
        organiser: m['organiser'],
        publisherId: m['publisher_id'],
        publisherName: m['publisher_name'] ?? (m['organiser'] ?? ''),
        publisherKind: m['publisher_kind'] as String?,
        createdBy: m['created_by'],
        topic: m['topic'],
        impact: m['impact'],
        onlineUrl: m['online_url'],
        coverPath: m['cover_path'],
        status: m['status'] ?? 'published',
        majorStatus: m['major_status'] ?? 'none',
        majorReason: m['major_reason'],
        speakers: ((m['speakers'] as List?) ?? const [])
            .map((e) => EventSpeaker.fromMap(Map<String, dynamic>.from(e)))
            .toList(),
        likes: (m['likes'] ?? 0) as int,
        comments: (m['comments'] ?? 0) as int,
        likedByMe: m['liked_by_me'] ?? false,
        editedAt: m['edited_at'] == null ? null : DateTime.parse(m['edited_at'].toString()).toLocal(),
        cancelledAt: m['cancelled_at'] == null ? null : DateTime.parse(m['cancelled_at'].toString()).toLocal(),
        cancelReason: m['cancel_reason'],
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        'description': description,
        'starts_at': startsAt.toIso8601String(),
        'ends_at': endsAt?.toIso8601String(),
        'location': location,
        'organiser': organiser,
        'publisher_id': publisherId,
        'publisher_name': publisherName,
        'publisher_kind': publisherKind,
        'created_by': createdBy,
        'topic': topic,
        'impact': impact,
        'online_url': onlineUrl,
        'cover_path': coverPath,
        'status': status,
        'edited_at': editedAt?.toIso8601String(),
        'cancelled_at': cancelledAt?.toIso8601String(),
        'cancel_reason': cancelReason,
        'major_status': majorStatus,
        'major_reason': majorReason,
        'speakers': speakers.map((e) => e.toMap()).toList(),
      };
}

class Club {
  final String id;
  final String name;
  final String description;
  final String? contact;
  final int memberCount;

  const Club({
    required this.id,
    required this.name,
    this.description = '',
    this.contact,
    this.memberCount = 0,
  });

  factory Club.fromMap(Map<String, dynamic> m) => Club(
        id: m['id'],
        name: m['name'],
        description: m['description'] ?? '',
        contact: m['contact'],
        memberCount: m['member_count'] ?? 0,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'description': description,
        'contact': contact,
        'member_count': memberCount,
      };
}

class TimetableEntry {
  final String id;
  final String courseCode;
  final String? courseName;
  final int dayOfWeek; // 1 = Monday … 7 = Sunday
  final String startTime; // "08:00"
  final String endTime; // "10:00"
  final String? room;
  final String? lecturer;
  final String source;

  const TimetableEntry({
    required this.id,
    required this.courseCode,
    this.courseName,
    required this.dayOfWeek,
    required this.startTime,
    required this.endTime,
    this.room,
    this.lecturer,
    this.source = 'manual',
  });

  factory TimetableEntry.fromMap(Map<String, dynamic> m) => TimetableEntry(
        id: m['id'],
        courseCode: m['course_code'],
        courseName: m['course_name'],
        dayOfWeek: m['day_of_week'],
        startTime: (m['start_time'] as String).substring(0, 5),
        endTime: (m['end_time'] as String).substring(0, 5),
        room: m['room'],
        lecturer: m['lecturer'],
        source: m['source'] ?? 'manual',
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'course_code': courseCode,
        'course_name': courseName,
        'day_of_week': dayOfWeek,
        'start_time': startTime,
        'end_time': endTime,
        'room': room,
        'lecturer': lecturer,
        'source': source,
      };
}

class SearchHit {
  final String title;
  final String subtitle;
  final String route;
  final double score;
  final String kind; // office | announcement | event | group | club
  const SearchHit({
    required this.title,
    required this.subtitle,
    required this.route,
    required this.score,
    required this.kind,
  });
}
