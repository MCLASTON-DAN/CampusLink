import 'dart:async';
import 'dart:typed_data';

import 'package:campuslink/core/image_tools.dart';
import 'package:campuslink/data/community_models.dart';
import 'package:campuslink/data/community_repository.dart';
import 'package:campuslink/data/local_repository.dart';
import 'package:campuslink/data/models.dart';
import 'package:campuslink/data/providers.dart';
import 'package:campuslink/data/smart_search.dart';
import 'package:campuslink/features/announcements/announcements_screen.dart';
import 'package:campuslink/features/buddy/buddy_screen.dart';
import 'package:campuslink/features/community/news_screen.dart';
import 'package:campuslink/features/engage/feedback_inbox.dart';
import 'package:campuslink/features/requests/requests_screen.dart';
import 'package:campuslink/features/search/where_screen.dart';
import 'package:campuslink/features/study/study_screen.dart';
import 'package:campuslink/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

/// Pretend server with a lot of data, counting what the app asks for.
class _Big extends LocalRepository {
  _Big(super.prefs);
  int announcementCalls = 0, eventCalls = 0, searchCalls = 0;
  Object? failPost;

  late final _all = [
    for (var i = 0; i < 95; i++)
      Announcement(id: 'a$i', title: 'Notice $i', body: 'Body $i', createdAt: DateTime(2026, 12, 1).subtract(Duration(hours: i)), audience: i == 1 ? 'year:9' : 'all'),
  ];

  @override
  Future<List<Announcement>> announcements({int limit = 30, DateTime? before}) async {
    announcementCalls++;
    return _all.where((a) => before == null || a.createdAt.isBefore(before)).take(limit).toList();
  }

  @override
  Future<void> postAnnouncement(Announcement a) async {
    if (failPost != null) throw failPost!;
    _all.insert(0, a);
  }

  @override
  Future<List<HelpRequest>> myRequests() async => [
                for (var i = 0; i < 1500; i++)
          HelpRequest(
              id: 'r$i', studentId: 's$i', officeId: null, title: 'Request $i', description: 'x', status: RequestStatus.open,
              createdAt: DateTime(2026, 12, 1), updatedAt: DateTime(2026, 12, 1)),
      ];

  @override
  Future<List<CampusEvent>> events() {
    eventCalls++;
    return super.events();
  }

  @override
  Future<({List<Announcement> announcements, List<Post> posts})> searchNotices(String word) {
    searchCalls++;
    return super.searchNotices(word);
  }
}

Future<_Big> _repo() async {
  SharedPreferences.setMockInitialValues({});
  final r = _Big(await SharedPreferences.getInstance());
  await r.signIn(email: 'student@cavendish.ac.ug', password: 'x');
  return r;
}

Widget _app(LocalRepository repo, Widget home, {List<Override> extra = const []}) => ProviderScope(
    overrides: [repositoryProvider.overrideWithValue(repo), ...extra], child: MaterialApp(home: home));

class _BrokenCommunity implements CommunityApi {
  bool broken = true;
  @override
  Future<Post?> post(String id) async => broken ? throw CommunityException('No internet connection. Check your data or Wi-Fi and try again.') : null;
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

void main() {
  test('announcement audience: match, no match, and "not filled in" never misses out', () {
    Announcement a(String who) => Announcement(id: '1', title: 't', body: 'b', audience: who, createdAt: DateTime(2026));
    const y1 = Profile(id: 'p', fullName: 'P', yearOfStudy: 1, programme: 'BDSAI');
    const blank = Profile(id: 'q', fullName: 'Q');
    expect(a('all').isFor(y1), isTrue);
    expect(a('year:1').isFor(y1), isTrue);
    expect(a('year:2').isFor(y1), isFalse);
    expect(a('year:2').isFor(blank), isTrue);
    expect(a('programme:bdsai').isFor(y1), isTrue);
  });

  test('poll: voted is known without knowing the answer', () {
    final p = PulsePoll.fromMap({'id': '1', 'question': 'q', 'options': ['a', 'b'], 'counts': [3, 2], 'voted': true});
    expect(p.voted, isTrue);
    expect(p.myVote, isNull);
    expect(p.total, 5);
  });

  test('group size and membership come from the count, not a member list', () {
    final g = StudyGroup.fromMap({'id': '1', 'name': 'n', 'course_code': 'C', 'max_members': 3, 'member_count': 3, 'joined': true});
    expect(g.isFull, isTrue);
    expect(g.hasMember('anyone'), isTrue);
  });

  test('raw errors never reach the student', () {
    expect(friendlyError(Exception('ClientException with SocketException: Failed host lookup')), contains('internet'));
    expect(friendlyError(StateError('Bad state: _x!')), isNot(contains('_x')));
    expect(friendlyError(Exception('This group is full.')), 'This group is full.');
    expect(friendlyError(CommunityException('Too big')), 'Too big');
  });

  test('pictures: a small copy for lists, found by its name', () {
    final big = img.Image(width: 1600, height: 1200);
    for (final p in big) {
      p.setRgb((p.x * 7) % 256, (p.y * 5) % 256, (p.x * p.y) % 256);
    }
    final full = Uint8List.fromList(img.encodeJpg(big, quality: 85));
    final small = makeThumb(full)!;
    final d = img.decodeJpg(small)!;
    expect(d.width, thumbSide);
    expect(small.length, lessThan(full.length ~/ 4));
    expect(makeThumb(Uint8List.fromList(img.encodeJpg(img.Image(width: 300, height: 200)))), isNull);
    expect(thumbUrl('https://x/u/abc_t.jpeg'), 'https://x/u/abc_ts.jpeg');
    expect(thumbUrl('https://x/u/old.jpeg'), 'https://x/u/old.jpeg', reason: 'older pictures have no small copy');
  });

  test('search word: the meaningful one', () {
    expect(SmartSearch.mainWord('where do I go to pay my fees'), 'fees');
    expect(SmartSearch.mainWord('a'), isNull);
  });

  testWidgets('announcements load 30 at a time and only for me', (t) async {
    final repo = (await t.runAsync(_repo))!;
    await t.pumpWidget(_app(repo, const AnnouncementsScreen()));
    await t.pumpAndSettle();
    expect(repo.announcementCalls, 1);
    expect(find.text('Notice 0'), findsOneWidget);
    expect(find.text('Notice 1'), findsNothing, reason: 'meant for another year');
    await t.scrollUntilVisible(find.text('Notice 94'), 600, scrollable: find.byType(Scrollable).last, maxScrolls: 200);
    expect(repo.announcementCalls, 4);
    await t.pumpAndSettle();
    expect(find.byType(LoadMoreRow), findsNothing);
  });

  testWidgets('a failed announcement keeps the text and says why', (t) async {
    final repo = (await t.runAsync(_repo))!..failPost = Exception('SocketException: no route');
    t.view.physicalSize = const Size(1080, 3200);
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(repo, const ComposeAnnouncementScreen()));
    await t.tap(find.textContaining('Read it once more'));
    await t.pumpAndSettle();
    expect(find.textContaining('clear title'), findsOneWidget);
    await t.enterText(find.byType(TextFormField).at(0), 'Exam changes');
    await t.enterText(find.byType(TextFormField).at(1), 'BDA2207 moved to Hall 2.');
    await t.tap(find.textContaining('Read it once more'));
    await t.pumpAndSettle();
    await t.tap(find.byType(Checkbox).last);
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Post'));
    await t.pumpAndSettle();
    expect(find.textContaining('No internet'), findsOneWidget);
    expect(find.text('BDA2207 moved to Hall 2.'), findsWidgets);
  });

  testWidgets('office with 1,500 requests opens fast: only visible cards are built', (t) async {
    final repo = (await t.runAsync(_repo))!;
    await t.pumpWidget(_app(repo, const RequestsScreen()));
    final w = Stopwatch()..start();
    await t.pumpAndSettle();
    w.stop();
    expect(find.byType(Card).evaluate().length, lessThan(30));
    expect(w.elapsedMilliseconds, lessThan(3000));
  });

  testWidgets('search waits for a pause and downloads lists once', (t) async {
    final repo = (await t.runAsync(_repo))!;
    await t.pumpWidget(_app(repo, const WhereScreen()));
    for (final s in ['f', 'fe', 'fee', 'fees']) {
      await t.enterText(find.byType(TextField), s);
      await t.pump(const Duration(milliseconds: 80));
    }
    await t.pumpAndSettle(const Duration(milliseconds: 400));
    expect(repo.searchCalls, 1);
    await t.enterText(find.byType(TextField), 'library');
    await t.pumpAndSettle(const Duration(milliseconds: 400));
    expect(repo.searchCalls, 2);
    expect(repo.eventCalls, lessThanOrEqualTo(2));
  });

  testWidgets('a post that cannot load offers "Try again", not an endless spinner', (t) async {
    final repo = (await t.runAsync(_repo))!;
    final api = _BrokenCommunity();
    await t.pumpWidget(_app(repo, const PostDetailScreen(postId: 'x'), extra: [communityProvider.overrideWithValue(api)]));
    await t.pump();
    await t.pump();
    expect(find.text('Try again'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    api.broken = false;
    await t.tap(find.text('Try again'));
    await t.pump();
    await t.pump();
    expect(find.text('Post not found'), findsOneWidget);
  });

  testWidgets('study groups page has no pretend tutor button', (t) async {
    final repo = (await t.runAsync(_repo))!;
    await t.pumpWidget(_app(repo, const StudyScreen()));
    await t.pumpAndSettle();
    expect(find.text('Ask'), findsNothing);
    expect(find.textContaining('members'), findsWidgets);
    await t.enterText(find.byType(TextField), 'java');
    await t.pumpAndSettle(const Duration(milliseconds: 400));
    expect(find.text('Java fundamentals'), findsOneWidget);
    expect(find.text('BDA2207 Visualisation crew'), findsNothing);
  });

  testWidgets('buddy: match shows the mentor', (t) async {
    final repo = (await t.runAsync(_repo))!;
    await t.pumpWidget(_app(repo, const BuddyScreen()));
    await t.pumpAndSettle();
    await t.tap(find.text('Match me with a buddy'));
    await t.pumpAndSettle();
    expect(find.textContaining('Your mentor'), findsOneWidget);
    expect(find.text('Match me with a buddy'), findsNothing);
  });

  testWidgets('feedback inbox is for reviewers only', (t) async {
    final repo = (await t.runAsync(_repo))!;
    await t.runAsync(() => repo.submitFeedback(topic: 'Food', message: 'Longer canteen hours please', sentiment: 'negative'));
    await t.pumpWidget(_app(repo, const FeedbackInboxScreen()));
    await t.pumpAndSettle();
    expect(find.text('Longer canteen hours please'), findsNothing);
    await t.runAsync(() => repo.updateProfile(repo.currentUserSync!.copyWith(role: UserRole.superAdmin)));
    await t.pumpAndSettle();
    expect(find.text('Longer canteen hours please'), findsOneWidget);
  });
}
