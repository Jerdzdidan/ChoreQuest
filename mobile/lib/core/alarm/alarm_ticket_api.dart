import '../api/api_client.dart';
import '../session/session.dart';
import '../session/session_store.dart';

/// What a quest was doing when the phone told the server, for the
/// late-point rule (POST /my/quest-delays): put off from the ring screen
/// with Snooze or Stop for now, left unfinished, or started.
enum QuestDelay { snoozed, stopped, left, started }

/// What the phone does for a child with its alarm ticket for them
/// (routes/api.php), so it works with no one signed in: the ring screen,
/// and a quest session closed because the app signed the child out.
///
/// The signed-in child's own token stands in for a child the phone has no
/// ticket for.
class AlarmTicketApi {
  AlarmTicketApi(this.store);

  final SessionStore store;

  /// Best effort: a delay the phone cannot send is not counted, which is the
  /// child's gain, never their loss. The time recorded is the server's.
  Future<void> recordDelay(int childId, int assignmentId, QuestDelay kind) async {
    try {
      await _post(childId, '/my/quest-delays', {'assignment_id': assignmentId, 'kind': kind.name});
    } catch (_) {
      // See above.
    }
  }

  /// Tells the parent that an alarm timed out, or that its camera was
  /// missing (DV-7, DV-12). Throws when it cannot.
  Future<void> reportAlarmEvent(int childId, String kind, int assignmentId) =>
      _post(childId, '/my/alarm-events', {'kind': kind, 'assignment_id': assignmentId});

  /// A grown-up is signed in on this phone ([parent] carries their token):
  /// a ticket for every child of the household (POST /alarm-tickets), so
  /// the phone rings each child's quests with no one signed in, no child
  /// having to sign in here first. Throws when the server cannot be reached.
  Future<void> fetchForHousehold(ApiClient parent, String deviceKey) async {
    final body = await parent.post('/alarm-tickets', body: {'device_key': deviceKey});
    await store.keepAlarmTickets([
      for (final entry in (body['tickets'] as List? ?? const []).cast<Map<String, dynamic>>())
        if (entry['child'] case final Map<String, dynamic> child)
          AlarmTicket(
            childId: child['id'] as int,
            ticket: entry['ticket'] as String,
            name: child['name'] as String,
            avatar: child['avatar'] as String,
          ),
    ]);
  }

  Future<void> _post(int childId, String path, Map<String, Object?> body) async {
    final token = await tokenFor(childId);
    if (token == null) return;
    await ApiClient(readToken: () async => token).post(path, body: body);
  }

  /// What the phone acts for [childId] with: its alarm ticket for them, else
  /// their own token when they are the one signed in; null with neither.
  Future<String?> tokenFor(int childId) async {
    final ticket = (await store.readAlarmTickets())?[childId];
    if (ticket != null) return ticket.ticket;
    final session = await store.readSession();
    return session is ChildSession && session.id == childId ? session.token : null;
  }
}
