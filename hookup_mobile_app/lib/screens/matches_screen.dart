import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../models/profile.dart';
import '../models/user.dart';
import '../services/api_service.dart';
import '../services/server_time.dart';
import '../widgets/profile_status.dart';
import '../widgets/shell_menu.dart';
import 'member_profile_screen.dart';

/// People to match with and your matches, each loaded a page at a time as
/// you scroll. People you are already matched with only appear under "Your
/// matches", and both lists can be searched by name or location.
class MatchesScreen extends StatefulWidget {
  const MatchesScreen({
    super.key,
    required this.user,
    required this.token,
    this.apiService,
    this.peoplePageSize = 12,
    this.matchesPageSize = 20,
  });

  final User user;
  final String token;
  final ApiService? apiService;
  final int peoplePageSize;
  final int matchesPageSize;

  @override
  State<MatchesScreen> createState() => _MatchesScreenState();
}

/// One paged list: keeps the rows, knows whether more exist, and never adds
/// the same key twice or runs two loads at once.
class _Pager<T> {
  _Pager({required this.pageSize, required this.keyOf});

  final int pageSize;
  final int Function(T row) keyOf;
  final List<T> items = <T>[];
  final Set<int> _keys = <int>{};
  int offset = 0;
  bool loading = false;
  bool hasMore = true;
  String? error;

  bool get isEmpty => items.isEmpty;

  void reset() {
    items.clear();
    _keys.clear();
    offset = 0;
    hasMore = true;
    error = null;
  }

  /// [rawCount] is how many rows the server returned (before local
  /// filtering), which tells whether another page may exist.
  void addPage(List<T> rows, int rawCount) {
    offset += rawCount;
    hasMore = rawCount >= pageSize;
    for (final row in rows) {
      if (_keys.add(keyOf(row))) {
        items.add(row);
      }
    }
  }
}

class _MatchesScreenState extends State<MatchesScreen> {
  late final ApiService _apiService = widget.apiService ?? ApiService();
  final Set<int> _matching = <int>{};
  final _peopleScroll = ScrollController();
  final _matchesScroll = ScrollController();
  late final _Pager<Profile> _people = _Pager<Profile>(
      pageSize: widget.peoplePageSize, keyOf: (Profile p) => p.userId);
  late final _Pager<Map<String, dynamic>> _matches =
      _Pager<Map<String, dynamic>>(
    pageSize: widget.matchesPageSize,
    keyOf: (Map<String, dynamic> row) =>
        int.tryParse(_read(row, <String>['user_id', 'id'])) ?? row.hashCode,
  );

  final _searchController = TextEditingController();

  /// Search text; filters both lists by name or location.
  String _query = '';

  /// Everyone you are already matched with, kept out of "People to match
  /// with". Loaded once per browse (before the first people page).
  final Set<int> _matchedIds = <int>{};
  Future<void>? _matchedIdsLoad;

  /// Same seed for every page of one browse, so the shuffled order holds.
  int _seed = Random().nextInt(1 << 30);
  String? _myCity;
  bool _cityLoaded = false;

  @override
  void initState() {
    super.initState();
    _peopleScroll.addListener(() => _onScroll(_peopleScroll, _loadMorePeople));
    _matchesScroll
        .addListener(() => _onScroll(_matchesScroll, _loadMoreMatches));
    _refresh();
  }

  @override
  void dispose() {
    _peopleScroll.dispose();
    _matchesScroll.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onScroll(
      ScrollController controller, Future<void> Function() loadMore) {
    if (controller.hasClients && controller.position.extentAfter < 300) {
      loadMore();
    }
  }

  Future<String?> _city() async {
    if (!_cityLoaded) {
      try {
        _myCity = (await _apiService.myProfile(widget.token))?.city;
      } on ApiException {
        _myCity = null;
      }
      _cityLoaded = true;
    }
    return _myCity;
  }

  /// Loads the ids of everyone you are matched with. If that fails the
  /// people list still loads (and the next refresh tries again).
  Future<void> _loadMatchedIds() {
    return _matchedIdsLoad ??= () async {
      try {
        final ids = await _apiService.matchedUserIds(widget.token);
        if (mounted) {
          setState(() => _matchedIds
            ..clear()
            ..addAll(ids));
        }
      } on ApiException {
        _matchedIdsLoad = null;
      }
    }();
  }

  Future<void> _refresh() async {
    setState(() {
      _seed = Random().nextInt(1 << 30);
      _people.reset();
      _matches.reset();
      _matchedIdsLoad = null;
    });
    await Future.wait<void>(
        <Future<void>>[_loadMorePeople(), _loadMoreMatches()]);
  }

  Future<void> _loadMorePeople() async {
    final pager = _people;
    if (pager.loading || !pager.hasMore) {
      return;
    }
    setState(() {
      pager.loading = true;
      pager.error = null;
    });
    try {
      await _loadMatchedIds();
      final page = await _apiService.discoveryProfilesPage(
        limit: pager.pageSize,
        offset: pager.offset,
        seed: _seed,
        city: await _city(),
      );
      if (!mounted) {
        return;
      }
      setState(() => pager.addPage(
            page
                .where((Profile p) =>
                    p.userId != widget.user.id &&
                    !_matchedIds.contains(p.userId))
                .toList(),
            page.length,
          ));
      _fillViewport(_peopleScroll, _loadMorePeople, pager);
    } on ApiException catch (error) {
      if (mounted) {
        setState(() => pager.error = error.message);
      }
    } finally {
      if (mounted) {
        setState(() => pager.loading = false);
      }
    }
  }

  Future<void> _loadMoreMatches() async {
    final pager = _matches;
    if (pager.loading || !pager.hasMore) {
      return;
    }
    setState(() {
      pager.loading = true;
      pager.error = null;
    });
    try {
      final page = await _apiService.myMatchesPage(
        widget.token,
        limit: pager.pageSize,
        offset: pager.offset,
        city: await _city(),
      );
      if (!mounted) {
        return;
      }
      setState(() => pager.addPage(page, page.length));
      _fillViewport(_matchesScroll, _loadMoreMatches, pager);
    } on ApiException catch (error) {
      if (mounted) {
        setState(() => pager.error = error.message);
      }
    } finally {
      if (mounted) {
        setState(() => pager.loading = false);
      }
    }
  }

  /// When a page doesn't fill the screen there is nothing to scroll, so load
  /// the next one straight away.
  void _fillViewport(ScrollController controller,
      Future<void> Function() loadMore, _Pager<dynamic> pager) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          pager.hasMore &&
          controller.hasClients &&
          controller.position.maxScrollExtent <= 0) {
        loadMore();
      }
    });
  }

  Future<void> _match(Profile profile) async {
    if (_matching.contains(profile.userId)) {
      return;
    }

    setState(() => _matching.add(profile.userId));
    try {
      await _apiService.matchUser(
        token: widget.token,
        userId: profile.userId,
      );
      _showMessage('Match request sent to ${profile.displayName}.');
      // They move from "People to match with" to "Your matches".
      setState(() {
        _matchedIds.add(profile.userId);
        _matches.reset();
      });
      await _loadMoreMatches();
    } on ApiException catch (error) {
      _showMessage(error.message);
    } finally {
      if (mounted) {
        setState(() => _matching.remove(profile.userId));
      }
    }
  }

  /// True when every word of the search appears in one of [fields] (so
  /// "ada lagos" finds Ada in Lagos). An empty search matches everyone.
  bool _matchesSearch(Iterable<String?> fields) {
    final terms = _query.trim().toLowerCase().split(RegExp(r'\s+'))
      ..removeWhere((String term) => term.isEmpty);
    if (terms.isEmpty) {
      return true;
    }
    final haystack = fields
        .whereType<String>()
        .map((String field) => field.toLowerCase())
        .toList(growable: false);
    return terms.every(
      (String term) => haystack.any((String field) => field.contains(term)),
    );
  }

  bool _showPerson(Profile profile) =>
      !_matchedIds.contains(profile.userId) &&
      _matchesSearch(<String?>[
        profile.displayName,
        profile.username,
        profile.city,
        profile.region,
        profile.locality,
      ]);

  bool _showMatch(Map<String, dynamic> match) => _matchesSearch(<String?>[
        for (final key in <String>[
          'display_name',
          'username',
          'city',
          'location_region',
          'location_locality',
        ])
          _read(match, <String>[key]),
      ]);

  void _setQuery(String value) {
    if (value != _query) {
      setState(() => _query = value);
    }
  }

  void _showMessage(String message) {
    if (!mounted) {
      return;
    }

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _openProfile(Profile profile, {bool isMatch = false}) {
    final openConversation = ShellScope.maybeOf(context)?.openConversation;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MemberProfileScreen(
          profile: profile,
          token: widget.token,
          currentUserId: widget.user.id,
          isMatch: isMatch,
          onOpenConversation: openConversation,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          leading: shellMenuButton(context),
          title: const Text('Matches'),
          actions: <Widget>[
            ...shellNotificationActions(context),
            IconButton(
              tooltip: 'Refresh',
              onPressed: _refresh,
              icon: const Icon(Icons.refresh),
            ),
          ],
          bottom: const TabBar(
            labelColor: Color(0xFFE91E63),
            indicatorColor: Color(0xFFE91E63),
            tabs: <Widget>[
              Tab(key: Key('tab-people'), text: 'People to match with'),
              Tab(key: Key('tab-matches'), text: 'Your matches'),
            ],
          ),
        ),
        body: Column(
          children: <Widget>[
            _SearchField(
              controller: _searchController,
              query: _query,
              onChanged: _setQuery,
            ),
            Expanded(
              child: TabBarView(
                children: <Widget>[
                  _PagedList<Profile>(
                    key: const PageStorageKey<String>('people'),
                    pager: _people,
                    controller: _peopleScroll,
                    visible: _showPerson,
                    emptyMessage: 'No profiles available.',
                    noResultsMessage: _query.trim().isEmpty
                        ? null
                        : 'No one matches "${_query.trim()}".',
                    onRefresh: _refresh,
                    onRetry: _loadMorePeople,
                    itemBuilder: (Profile profile) => _MatchCandidateTile(
                      profile: profile,
                      imageUrl: _apiService.resolveMediaUrl(profile.avatarUrl),
                      busy: _matching.contains(profile.userId),
                      onOpen: () => _openProfile(profile),
                      onMatch: () => _match(profile),
                    ),
                  ),
                  _PagedList<Map<String, dynamic>>(
                    key: const PageStorageKey<String>('matches'),
                    pager: _matches,
                    controller: _matchesScroll,
                    visible: _showMatch,
                    emptyMessage: 'No matches yet.',
                    noResultsMessage: _query.trim().isEmpty
                        ? null
                        : 'None of your matches match "${_query.trim()}".',
                    onRefresh: _refresh,
                    onRetry: _loadMoreMatches,
                    itemBuilder: (Map<String, dynamic> match) => _RawMatchTile(
                      match: match,
                      imageUrl: _apiService.resolveMediaUrl(
                          _read(match, <String>['avatar_url'])),
                      onTap: () =>
                          _openProfile(Profile.fromJson(match), isMatch: true),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.query,
    required this.onChanged,
  });

  final TextEditingController controller;
  final String query;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: TextField(
        key: const Key('matches-search'),
        controller: controller,
        onChanged: onChanged,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: 'Search by name or location',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: query.isEmpty
              ? null
              : IconButton(
                  key: const Key('matches-search-clear'),
                  tooltip: 'Clear search',
                  icon: const Icon(Icons.close),
                  onPressed: () {
                    controller.clear();
                    onChanged('');
                  },
                ),
          isDense: true,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
    );
  }
}

/// A list that shows a spinner while the first page loads, a footer spinner
/// while more load, and an error with retry.
class _PagedList<T> extends StatelessWidget {
  const _PagedList({
    super.key,
    required this.pager,
    required this.controller,
    required this.emptyMessage,
    required this.onRefresh,
    required this.onRetry,
    required this.itemBuilder,
    this.visible,
    this.noResultsMessage,
  });

  final _Pager<T> pager;
  final ScrollController controller;
  final String emptyMessage;

  /// Which loaded rows to show (search, already-matched); null shows all.
  /// When few rows are shown, more pages load until the screen fills.
  final bool Function(T item)? visible;

  /// Shown instead of [emptyMessage] when a search hides every row.
  final String? noResultsMessage;
  final Future<void> Function() onRefresh;
  final Future<void> Function() onRetry;
  final Widget Function(T item) itemBuilder;

  @override
  Widget build(BuildContext context) {
    final error = pager.error;
    // A short page leaves nothing to scroll (e.g. a tab that was hidden when
    // its first page arrived): ask for the next one once it is on screen.
    if (pager.hasMore && !pager.loading && error == null && !pager.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (controller.hasClients &&
            controller.position.maxScrollExtent <= 0 &&
            pager.hasMore &&
            !pager.loading) {
          onRetry();
        }
      });
    }
    if (pager.isEmpty && pager.loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (pager.isEmpty && error != null) {
      return _ErrorPanel(message: error, onRetry: onRetry);
    }
    final visible = this.visible;
    final items = visible == null
        ? pager.items
        : pager.items.where(visible).toList(growable: false);
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView.builder(
        controller: controller,
        physics: const AlwaysScrollableScrollPhysics(),
        // Bottom padding keeps the last row clear of the Invite button.
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 80),
        itemCount: items.length + 1,
        itemBuilder: (BuildContext context, int index) {
          if (index < items.length) {
            return itemBuilder(items[index]);
          }
          if (pager.loading) {
            return const Padding(
              padding: EdgeInsets.all(16),
              child: Center(
                  child: CircularProgressIndicator(
                      key: Key('matches-loading-more'))),
            );
          }
          if (error != null) {
            return Center(
              child: TextButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: Text('Could not load more. $error'),
              ),
            );
          }
          if (items.isEmpty && !pager.hasMore) {
            return _EmptyMessage(
              message: pager.isEmpty
                  ? emptyMessage
                  : noResultsMessage ?? emptyMessage,
            );
          }
          return const SizedBox(height: 8);
        },
      ),
    );
  }
}

class _MatchCandidateTile extends StatelessWidget {
  const _MatchCandidateTile({
    required this.profile,
    required this.imageUrl,
    required this.busy,
    required this.onOpen,
    required this.onMatch,
  });

  final Profile profile;
  final String imageUrl;
  final bool busy;
  final VoidCallback onOpen;
  final VoidCallback onMatch;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        onTap: onOpen,
        leading: ProfileAvatar(
          imageUrl: imageUrl,
          isOnline: profile.isOnline,
          isVerified: profile.hasSubmittedVerification,
        ),
        title: Text('${profile.displayName}, ${profile.age}'),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('${profile.city} - ${profile.bio}'),
            ProfileStatusBadges(profile: profile),
          ],
        ),
        trailing: ElevatedButton.icon(
          onPressed: busy ? null : onMatch,
          icon: busy
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.favorite),
          label: const Text('Match'),
        ),
      ),
    );
  }
}

class _RawMatchTile extends StatelessWidget {
  const _RawMatchTile({
    required this.match,
    required this.imageUrl,
    required this.onTap,
  });

  final Map<String, dynamic> match;
  final String imageUrl;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final name = _read(match, <String>[
      'display_name',
      'username',
      'matched_username',
      'email',
    ]);
    final status = _read(match, <String>['status', 'match_status']);
    final verificationStatus = _read(match, <String>['verification_status']);

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        onTap: onTap,
        leading: ProfileAvatar(
          imageUrl: imageUrl,
          isOnline: _isOnline(match),
          isVerified: verificationStatus.isNotEmpty,
        ),
        title: Text(name.isEmpty ? 'Match' : name),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(status.isEmpty ? _read(match, <String>['city']) : status),
            RowStatusBadges(
              isOnline: _isOnline(match),
              verificationStatus: verificationStatus,
            ),
          ],
        ),
      ),
    );
  }
}

bool _isOnline(Map<String, dynamic> row) {
  final raw = _read(row, <String>['last_seen_at', 'last_login_at']);
  if (raw.isEmpty) {
    return false;
  }
  final seenAt = parseServerTime(raw);
  if (seenAt == null) {
    return false;
  }
  return DateTime.now().difference(seenAt).inMinutes <= 5;
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(Icons.error_outline, size: 42, color: Color(0xFFE91E63)),
            const SizedBox(height: 10),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            ElevatedButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}

class _EmptyMessage extends StatelessWidget {
  const _EmptyMessage({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Center(child: Text(message)),
    );
  }
}

String _read(Map<String, dynamic> row, List<String> keys) {
  for (final key in keys) {
    final value = row[key];
    if (value != null && value.toString().trim().isNotEmpty) {
      return value.toString();
    }
  }
  return '';
}
