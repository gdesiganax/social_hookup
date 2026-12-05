import 'package:material_ui/material_ui.dart';

import '../models/location_catalog.dart';
import '../models/profile.dart';
import '../models/user.dart';
import '../services/api_service.dart';
import '../services/post_media_picker.dart';
import '../widgets/app_network_image.dart';
import '../widgets/location_picker.dart';
import '../widgets/profile_status.dart';
import '../widgets/shell_menu.dart';
import 'member_profile_screen.dart';
import '../services/server_time.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({
    super.key,
    required this.user,
    required this.token,
  });

  final User user;
  final String token;

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  static const int _pageSize = 10;

  final _apiService = ApiService();
  final _postController = TextEditingController();
  final _scrollController = ScrollController();

  List<Profile> _quickMatches = const <Profile>[];
  List<Map<String, dynamic>> _posts = <Map<String, dynamic>>[];
  PickedPostImage? _selectedImage;
  String? _errorMessage;
  bool _isLoading = true;
  bool _isLoadingMore = false;
  bool _hasMorePosts = true;
  bool _isPosting = false;
  int _postOffset = 0;

  /// Location catalog and the member's own location (decides which
  /// location-targeted posts they see).
  LocationCatalog _catalog = LocationCatalog.empty;
  LocationSelection? _myLocation;

  /// Audience for the next post: null = everyone, otherwise a location.
  LocationSelection? _postAudience;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_handleScroll);
    _loadInitial();
    _loadLocations();
  }

  Future<void> _loadLocations() async {
    try {
      final catalog = await _apiService.locationCatalog();
      final mine = await _apiService.myLocation(widget.token);
      if (mounted) {
        setState(() {
          _catalog = catalog;
          _myLocation = mine;
        });
      }
    } on ApiException catch (error) {
      // Older servers without location support: posting stays "everyone".
      debugPrint('Locations unavailable: $error');
    }
  }

  Future<void> _editMyLocation() async {
    if (_catalog.isEmpty) {
      _showMessage('Locations are not available right now.');
      return;
    }
    final selection = await showLocationPicker(
      context: context,
      catalog: _catalog,
      title: 'Your location',
      description:
          'Used to show you posts shared with your area. Add your local '
          'government area to also see posts meant for it.',
      initial: _myLocation,
      requireRegion: true,
    );
    if (selection == null || !mounted) {
      return;
    }
    try {
      final saved = await _apiService.saveMyLocation(
        token: widget.token,
        location: selection,
      );
      if (!mounted) {
        return;
      }
      setState(() => _myLocation = saved);
      _showMessage('Location saved.');
      await _loadInitial();
    } on ApiException catch (error) {
      _showMessage(error.message);
    }
  }

  /// Opens the location picker for a post audience. Returns null when the
  /// member cancels.
  Future<LocationSelection?> _pickAudienceLocation(
      LocationSelection? current) {
    return showLocationPicker(
      context: context,
      catalog: _catalog,
      title: 'Who should see this post?',
      description: 'Only members in this location will see it. Choose a '
          'whole country, a state, or a single local government area.',
      initial: current ??
          _myLocation ??
          LocationSelection(countryCode: _catalog.countries.first.code),
      confirmLabel: 'Use this location',
    );
  }

  Future<void> _setAudienceMode({required bool locationBased}) async {
    if (!locationBased) {
      setState(() => _postAudience = null);
      return;
    }
    if (_catalog.isEmpty) {
      _showMessage('Location posting is not available right now.');
      return;
    }
    final selection = await _pickAudienceLocation(_postAudience);
    if (selection != null && mounted) {
      setState(() => _postAudience = selection);
    }
  }

  Future<void> _changePostAudience(Map<String, dynamic> post) async {
    final postId = _readInt(post, <String>['id', 'post_id']);
    if (postId == null || _catalog.isEmpty) {
      return;
    }
    final current = (post['audience'] ?? 'general') == 'location'
        ? LocationSelection.fromRow(
            post,
            countryKey: 'target_country_code',
            regionKey: 'target_region',
            localityKey: 'target_locality',
          )
        : null;

    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (BuildContext context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const ListTile(
              title: Text(
                'Who can see this post?',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.public),
              title: const Text('Everyone'),
              subtitle: const Text('The whole community'),
              trailing: current == null ? const Icon(Icons.check) : null,
              onTap: () => Navigator.of(context).pop('general'),
            ),
            ListTile(
              leading: const Icon(Icons.place_outlined),
              title: const Text('A location'),
              subtitle: Text(current == null
                  ? 'Members in a country, state or LGA'
                  : _catalog.label(current)),
              trailing: current != null ? const Icon(Icons.check) : null,
              onTap: () => Navigator.of(context).pop('location'),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) {
      return;
    }

    LocationSelection? audience;
    if (choice == 'location') {
      audience = await _pickAudienceLocation(current);
      if (audience == null) {
        return;
      }
    }
    try {
      await _apiService.changePostAudience(
        token: widget.token,
        postId: postId,
        audience: audience,
      );
      _showMessage(audience == null
          ? 'Post is now visible to everyone.'
          : 'Post is now visible in ${_catalog.label(audience)}.');
      await _loadInitial();
    } on ApiException catch (error) {
      _showMessage(error.message);
    }
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_handleScroll)
      ..dispose();
    _postController.dispose();
    super.dispose();
  }

  Future<void> _loadInitial() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _postOffset = 0;
      _hasMorePosts = true;
    });

    try {
      final profiles = await _apiService.discoveryProfiles();
      final posts = await _apiService.feedPosts(
        widget.token,
        limit: _pageSize,
        offset: 0,
      );

      if (!mounted) {
        return;
      }

      setState(() {
        _quickMatches = profiles
            .where((Profile profile) => profile.userId != widget.user.id)
            .take(8)
            .toList(growable: false);
        _posts = posts;
        _postOffset = posts.length;
        _hasMorePosts = posts.length == _pageSize;
        _isLoading = false;
      });
    } on ApiException catch (error) {
      if (mounted) {
        setState(() {
          _errorMessage = error.message;
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _loadMorePosts() async {
    if (_isLoading || _isLoadingMore || !_hasMorePosts) {
      return;
    }

    setState(() => _isLoadingMore = true);
    try {
      final nextPosts = await _apiService.feedPosts(
        widget.token,
        limit: _pageSize,
        offset: _postOffset,
      );

      if (!mounted) {
        return;
      }

      setState(() {
        _posts = <Map<String, dynamic>>[..._posts, ...nextPosts];
        _postOffset += nextPosts.length;
        _hasMorePosts = nextPosts.length == _pageSize;
        _isLoadingMore = false;
      });
    } on ApiException catch (error) {
      if (mounted) {
        setState(() => _isLoadingMore = false);
        _showMessage(error.message);
      }
    }
  }

  void _handleScroll() {
    if (!_scrollController.hasClients) {
      return;
    }

    final position = _scrollController.position;
    if (position.extentAfter < 420) {
      _loadMorePosts();
    }
  }

  Future<void> _pickImage() async {
    try {
      final image = await pickPostImage();
      if (!mounted) {
        return;
      }
      if (image == null) {
        // The user closed the picker without choosing an image.
        return;
      }
      setState(() => _selectedImage = image);
    } catch (error) {
      // The picker throws plain, user-facing sentences; anything else (a
      // plugin or permission error) is replaced with a friendly message.
      debugPrint('Image picker failed: $error');
      _showMessage(error is String
          ? error
          : 'Could not open your photos. Please try again.');
    }
  }

  Future<void> _createPost() async {
    final content = _postController.text.trim();
    if (_isPosting) {
      return;
    }
    if (content.length < 3) {
      _showMessage('Write a little more before posting.');
      return;
    }

    setState(() => _isPosting = true);
    try {
      await _apiService.createPost(
        token: widget.token,
        content: content,
        imageBytes: _selectedImage?.bytes,
        imageFilename: _selectedImage?.name,
        imageMimeType: _selectedImage?.mimeType,
        audience: _postAudience,
      );
      _postController.clear();
      setState(() => _selectedImage = null);
      await _loadInitial();
      final audience = _postAudience;
      _showMessage(audience == null
          ? 'Post published to everyone.'
          : 'Post published to ${_catalog.label(audience)}.');
    } on ApiException catch (error) {
      _showMessage(error.message);
    } finally {
      if (mounted) {
        setState(() => _isPosting = false);
      }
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

  void _openProfile(Profile profile) {
    final openConversation = ShellScope.maybeOf(context)?.openConversation;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MemberProfileScreen(
          profile: profile,
          token: widget.token,
          currentUserId: widget.user.id,
          onOpenConversation: openConversation,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: shellMenuButton(context),
        title: const Text('Dashboard'),
        actions: <Widget>[
          ...shellNotificationActions(context),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loadInitial,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    final errorMessage = _errorMessage;
    if (errorMessage != null) {
      return _ErrorState(message: errorMessage, onRetry: _loadInitial);
    }

    return RefreshIndicator(
      onRefresh: _loadInitial,
      child: ListView(
        controller: _scrollController,
        // Bottom padding keeps the last post clear of the share button.
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
        children: <Widget>[
          Text(
            'Quick matches',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 116,
            child: _quickMatches.isEmpty
                ? const _EmptyBlock(message: 'No profiles available.')
                : ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: _quickMatches.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 10),
                    itemBuilder: (BuildContext context, int index) {
                      final profile = _quickMatches[index];
                      return _QuickMatch(
                        profile: profile,
                        apiService: _apiService,
                        onTap: () => _openProfile(profile),
                      );
                    },
                  ),
          ),
          const SizedBox(height: 18),
          if (!_catalog.isEmpty) ...<Widget>[
            _MyLocationBanner(
              label: _myLocation == null ? null : _catalog.label(_myLocation!),
              onEdit: _editMyLocation,
            ),
            const SizedBox(height: 12),
          ],
          _PostComposer(
            controller: _postController,
            selectedImage: _selectedImage,
            isPosting: _isPosting,
            onPickImage: _pickImage,
            onRemoveImage: () => setState(() => _selectedImage = null),
            onPost: _createPost,
            locationsAvailable: !_catalog.isEmpty,
            audienceLabel: _postAudience == null
                ? null
                : _catalog.label(_postAudience!),
            onAudienceModeChanged: (bool locationBased) =>
                _setAudienceMode(locationBased: locationBased),
            onChangeAudienceLocation: () =>
                _setAudienceMode(locationBased: true),
          ),
          const SizedBox(height: 18),
          Text(
            'Feed',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 10),
          if (_posts.isEmpty)
            const _EmptyBlock(message: 'No posts yet.')
          else
            for (final post in _posts)
              _PostTile(
                key: ValueKey<Object?>(post['id']),
                post: post,
                token: widget.token,
                currentUserId: widget.user.id,
                apiService: _apiService,
                onChangeAudience: !_catalog.isEmpty &&
                        _readInt(post, <String>['user_id']) == widget.user.id
                    ? () => _changePostAudience(post)
                    : null,
              ),
          if (_isLoadingMore)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 18),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (!_hasMorePosts && _posts.isNotEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 18),
              child: Center(
                child: Text(
                  'You are all caught up.',
                  style: TextStyle(color: Color(0xFF6B5961)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _QuickMatch extends StatelessWidget {
  const _QuickMatch({
    required this.profile,
    required this.apiService,
    required this.onTap,
  });

  final Profile profile;
  final ApiService apiService;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: 86,
        child: Column(
          children: <Widget>[
            ProfileAvatar(
              imageUrl: apiService.resolveMediaUrl(profile.avatarUrl),
              isOnline: profile.isOnline,
              isVerified: profile.hasSubmittedVerification,
              radius: 34,
            ),
            const SizedBox(height: 7),
            Text(
              profile.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            Text(
              profile.city,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: Color(0xFF6B5961)),
            ),
          ],
        ),
      ),
    );
  }
}

class _MyLocationBanner extends StatelessWidget {
  const _MyLocationBanner({required this.label, required this.onEdit});

  /// null when the member has not set a location yet.
  final String? label;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final hasLocation = label != null;
    return Material(
      color: hasLocation ? Colors.white : const Color(0xFFFFF1F6),
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: onEdit,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: <Widget>[
              Icon(
                hasLocation ? Icons.my_location : Icons.location_off_outlined,
                color: const Color(0xFFE91E63),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  hasLocation
                      ? 'Your location: $label'
                      : 'Set your location to see posts shared with your area.',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              Text(
                hasLocation ? 'Change' : 'Set',
                style: const TextStyle(
                  color: Color(0xFFE91E63),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PostComposer extends StatelessWidget {
  const _PostComposer({
    required this.controller,
    required this.selectedImage,
    required this.isPosting,
    required this.onPickImage,
    required this.onRemoveImage,
    required this.onPost,
    required this.locationsAvailable,
    required this.audienceLabel,
    required this.onAudienceModeChanged,
    required this.onChangeAudienceLocation,
  });

  final TextEditingController controller;
  final PickedPostImage? selectedImage;
  final bool isPosting;
  final VoidCallback onPickImage;
  final VoidCallback onRemoveImage;
  final VoidCallback onPost;
  final bool locationsAvailable;

  /// null = everyone; otherwise the chosen location's label.
  final String? audienceLabel;
  final ValueChanged<bool> onAudienceModeChanged;
  final VoidCallback onChangeAudienceLocation;

  @override
  Widget build(BuildContext context) {
    final image = selectedImage;

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            TextField(
              controller: controller,
              minLines: 2,
              maxLines: 4,
              decoration: InputDecoration(
                hintText: audienceLabel == null
                    ? 'Share something with everyone...'
                    : 'Share something with $audienceLabel...',
                border: const OutlineInputBorder(),
              ),
            ),
            if (locationsAvailable) ...<Widget>[
              const SizedBox(height: 10),
              _AudienceSelector(
                audienceLabel: audienceLabel,
                enabled: !isPosting,
                onModeChanged: onAudienceModeChanged,
                onChangeLocation: onChangeAudienceLocation,
              ),
            ],
            if (image != null) ...<Widget>[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                height: 44,
                decoration: BoxDecoration(
                  border: Border.all(color: const Color(0xFFE8DCE2)),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: <Widget>[
                    const Icon(Icons.image, color: Color(0xFFE91E63)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        image.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Remove image',
                      onPressed: isPosting ? null : onRemoveImage,
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                OutlinedButton.icon(
                  onPressed: isPosting ? null : onPickImage,
                  icon: const Icon(Icons.image_outlined),
                  label: const Text('Picture'),
                ),
                const Spacer(),
                ElevatedButton.icon(
                  onPressed: isPosting ? null : onPost,
                  icon: isPosting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.send),
                  label: const Text('Post'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AudienceSelector extends StatelessWidget {
  const _AudienceSelector({
    required this.audienceLabel,
    required this.enabled,
    required this.onModeChanged,
    required this.onChangeLocation,
  });

  final String? audienceLabel;
  final bool enabled;
  final ValueChanged<bool> onModeChanged;
  final VoidCallback onChangeLocation;

  @override
  Widget build(BuildContext context) {
    final locationBased = audienceLabel != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const Text(
          'Who can see this?',
          style: TextStyle(fontSize: 12, color: Color(0xFF6B5961)),
        ),
        const SizedBox(height: 6),
        SegmentedButton<bool>(
          showSelectedIcon: false,
          segments: const <ButtonSegment<bool>>[
            ButtonSegment<bool>(
              value: false,
              icon: Icon(Icons.public),
              label: Text('General'),
            ),
            ButtonSegment<bool>(
              value: true,
              icon: Icon(Icons.place_outlined),
              label: Text('Location'),
            ),
          ],
          selected: <bool>{locationBased},
          onSelectionChanged: enabled
              ? (Set<bool> value) => onModeChanged(value.first)
              : null,
        ),
        const SizedBox(height: 6),
        if (locationBased)
          Row(
            children: <Widget>[
              const Icon(Icons.place, size: 16, color: Color(0xFFE91E63)),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  'Only members in $audienceLabel will see this post.',
                  style: const TextStyle(fontSize: 13),
                ),
              ),
              TextButton(
                onPressed: enabled ? onChangeLocation : null,
                child: const Text('Change'),
              ),
            ],
          )
        else
          const Text(
            'Visible to the whole community.',
            style: TextStyle(fontSize: 13),
          ),
      ],
    );
  }
}

class _PostTile extends StatefulWidget {
  const _PostTile({
    super.key,
    required this.post,
    required this.token,
    required this.currentUserId,
    required this.apiService,
    this.onChangeAudience,
    this.showCommentsInitially = false,
  });

  final Map<String, dynamic> post;
  final String token;
  final int currentUserId;
  final ApiService apiService;

  /// Set only for the member's own posts.
  final VoidCallback? onChangeAudience;

  /// Opens the comment thread right away (post opened from a notification).
  final bool showCommentsInitially;

  @override
  State<_PostTile> createState() => _PostTileState();
}

class _PostTileState extends State<_PostTile> {
  final _commentController = TextEditingController();
  List<Map<String, dynamic>> _comments = const <Map<String, dynamic>>[];
  bool _commentsOpen = false;
  bool _loadingComments = false;
  bool _postingComment = false;
  bool _liking = false;
  bool _likedByMe = false;
  late int _likesCount;
  late int _commentsCount;

  int? get _postId => _readInt(widget.post, <String>['id', 'post_id']);

  @override
  void initState() {
    super.initState();
    _likesCount = _readInt(widget.post, <String>['likes_count']) ?? 0;
    _commentsCount = _readInt(widget.post, <String>['comments_count']) ?? 0;
    if (widget.showCommentsInitially) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _toggleComments());
    }
  }

  @override
  void dispose() {
    _commentController.dispose();
    super.dispose();
  }

  Future<void> _toggleComments() async {
    setState(() => _commentsOpen = !_commentsOpen);
    if (_commentsOpen && _comments.isEmpty) {
      await _loadComments();
    }
  }

  Future<void> _loadComments() async {
    final postId = _postId;
    if (postId == null || _loadingComments) {
      return;
    }

    setState(() => _loadingComments = true);
    try {
      final comments = await widget.apiService.postComments(
        token: widget.token,
        postId: postId,
      );
      if (mounted) {
        setState(() {
          _comments = comments;
          _loadingComments = false;
        });
      }
    } on ApiException catch (error) {
      if (mounted) {
        setState(() => _loadingComments = false);
        _showMessage(error.message);
      }
    }
  }

  Future<void> _likePost() async {
    final postId = _postId;
    if (postId == null || _liking || _likedByMe) {
      return;
    }

    setState(() => _liking = true);
    try {
      await widget.apiService.likePost(token: widget.token, postId: postId);
      if (mounted) {
        setState(() {
          _likesCount += 1;
          _likedByMe = true;
          _liking = false;
        });
      }
    } on ApiException catch (error) {
      if (mounted) {
        setState(() => _liking = false);
        _showMessage(error.message);
      }
    }
  }

  Future<void> _postComment() async {
    final postId = _postId;
    final body = _commentController.text.trim();
    if (postId == null || body.isEmpty || _postingComment) {
      return;
    }

    setState(() => _postingComment = true);
    try {
      await widget.apiService.createComment(
        token: widget.token,
        postId: postId,
        body: body,
      );
      _commentController.clear();
      final comments = await widget.apiService.postComments(
        token: widget.token,
        postId: postId,
      );
      if (mounted) {
        setState(() {
          _comments = comments;
          _commentsCount += 1;
          _commentsOpen = true;
          _postingComment = false;
        });
      }
    } on ApiException catch (error) {
      if (mounted) {
        setState(() => _postingComment = false);
        _showMessage(error.message);
      }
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

  @override
  Widget build(BuildContext context) {
    final content = _read(widget.post, <String>['content', 'body', 'text']);
    final author = _read(widget.post, <String>[
      'display_name',
      'username',
      'author_name',
      'email',
    ]);
    final postedAt =
        parseServerTime(_read(widget.post, <String>['created_at', 'updated_at']));
    final createdAt = postedAt == null ? '' : formatDateTime(postedAt);
    final avatarUrl = widget.apiService.resolveMediaUrl(
      _read(widget.post, <String>['avatar_url']),
    );
    final mediaUrl = widget.apiService.resolveMediaUrl(
      _read(widget.post, <String>['media_url', 'image_url', 'photo_url']),
    );
    final mediaType = _read(widget.post, <String>['media_type']);
    final isLocationPost = (widget.post['audience'] ?? 'general') == 'location';
    final audienceLabel = _read(widget.post, <String>['audience_label']);
    final onChangeAudience = widget.onChangeAudience;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                ProfileAvatar(
                  key: const Key('post-author-avatar'),
                  imageUrl: avatarUrl,
                  isOnline: _isOnline(widget.post),
                  isVerified:
                      _read(widget.post, <String>['verification_status'])
                          .isNotEmpty,
                  radius: 20,
                  tooltip: 'View ${author.isEmpty ? 'member' : author}\'s profile',
                  onTap: () => _openAuthorProfile(context, widget.post,
                      token: widget.token,
                      currentUserId: widget.currentUserId,
                      apiService: widget.apiService),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        author.isEmpty ? 'Member' : author,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      RowStatusBadges(
                        isOnline: _isOnline(widget.post),
                        verificationStatus:
                            _read(widget.post, <String>['verification_status']),
                      ),
                      if (createdAt.isNotEmpty)
                        Text(
                          createdAt,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF6B5961),
                          ),
                        ),
                      if (isLocationPost && audienceLabel.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: _AudienceChip(label: audienceLabel),
                        ),
                    ],
                  ),
                ),
                if (onChangeAudience != null)
                  PopupMenuButton<String>(
                    tooltip: 'Post options',
                    onSelected: (_) => onChangeAudience(),
                    itemBuilder: (BuildContext context) =>
                        const <PopupMenuEntry<String>>[
                      PopupMenuItem<String>(
                        value: 'audience',
                        child: ListTile(
                          leading: Icon(Icons.visibility_outlined),
                          title: Text('Change audience'),
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(content.isEmpty ? widget.post.toString() : content),
            if (mediaUrl.isNotEmpty) ...<Widget>[
              const SizedBox(height: 12),
              _PostMedia(mediaUrl: mediaUrl, mediaType: mediaType),
            ],
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                TextButton.icon(
                  onPressed: _liking || _likedByMe ? null : _likePost,
                  icon: _liking
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          _likedByMe ? Icons.favorite : Icons.favorite_border,
                        ),
                  label: Text('$_likesCount likes'),
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: _toggleComments,
                  icon: Icon(
                    _commentsOpen
                        ? Icons.chat_bubble
                        : Icons.chat_bubble_outline,
                  ),
                  label: Text('$_commentsCount comments'),
                ),
              ],
            ),
            if (_commentsOpen) ...<Widget>[
              const Divider(),
              _buildComments(),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: _commentController,
                      minLines: 1,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        hintText: 'Write a comment...',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Post comment',
                    onPressed: _postingComment ? null : _postComment,
                    icon: _postingComment
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.send),
                    color: const Color(0xFFE91E63),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildComments() {
    if (_loadingComments) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    if (_comments.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text(
          'No comments yet.',
          style: TextStyle(color: Color(0xFF6B5961)),
        ),
      );
    }

    return Column(
      children: <Widget>[
        for (final comment in _comments)
          _CommentTile(
            comment: comment,
            apiService: widget.apiService,
            token: widget.token,
            currentUserId: widget.currentUserId,
          ),
      ],
    );
  }
}

class _PostMedia extends StatelessWidget {
  const _PostMedia({
    required this.mediaUrl,
    required this.mediaType,
  });

  final String mediaUrl;
  final String mediaType;

  @override
  Widget build(BuildContext context) {
    if (mediaType == 'video') {
      return Container(
        height: 180,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0xFFF1E7EC),
          borderRadius: BorderRadius.circular(8),
        ),
        child: const Icon(Icons.videocam, size: 44, color: Color(0xFFE91E63)),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: AspectRatio(
        aspectRatio: 4 / 3,
        child: AppNetworkImage(url: mediaUrl),
      ),
    );
  }
}

/// Opens the profile of the member who wrote [row] (a post or comment).
void _openAuthorProfile(
  BuildContext context,
  Map<String, dynamic> row, {
  required String token,
  required int currentUserId,
  required ApiService apiService,
}) {
  openMemberProfile(
    context,
    token: token,
    userId: _readInt(row, <String>['user_id', 'author_id']) ?? 0,
    currentUserId: currentUserId,
    fallback: row,
    apiService: apiService,
  );
}

class _CommentTile extends StatelessWidget {
  const _CommentTile({
    required this.comment,
    required this.apiService,
    required this.token,
    required this.currentUserId,
  });

  final Map<String, dynamic> comment;
  final ApiService apiService;
  final String token;
  final int currentUserId;

  @override
  Widget build(BuildContext context) {
    final author =
        _read(comment, <String>['display_name', 'username', 'email']);
    final body = _read(comment, <String>['body', 'content', 'comment']);
    final avatarUrl = apiService.resolveMediaUrl(
      _read(comment, <String>['avatar_url']),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          ProfileAvatar(
            key: const Key('comment-author-avatar'),
            imageUrl: avatarUrl,
            isOnline: _isOnline(comment),
            isVerified:
                _read(comment, <String>['verification_status']).isNotEmpty,
            radius: 16,
            tooltip: 'View ${author.isEmpty ? 'member' : author}\'s profile',
            onTap: () => _openAuthorProfile(context, comment,
                token: token,
                currentUserId: currentUserId,
                apiService: apiService),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFF8F3F5),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    author.isEmpty ? 'Member' : author,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  RowStatusBadges(
                    isOnline: _isOnline(comment),
                    verificationStatus:
                        _read(comment, <String>['verification_status']),
                  ),
                  const SizedBox(height: 2),
                  Text(body),
                ],
              ),
            ),
          ),
        ],
      ),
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

int? _readInt(Map<String, dynamic> row, List<String> keys) {
  for (final key in keys) {
    final value = row[key];
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.toInt();
    }
    final parsed = int.tryParse(value?.toString() ?? '');
    if (parsed != null) {
      return parsed;
    }
  }
  return null;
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

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry});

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

class _EmptyBlock extends StatelessWidget {
  const _EmptyBlock({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Center(child: Text(message)),
    );
  }
}

class _AudienceChip extends StatelessWidget {
  const _AudienceChip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF1F6),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Icon(Icons.place, size: 13, color: Color(0xFFE91E63)),
          const SizedBox(width: 3),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: Color(0xFF8E1446)),
            ),
          ),
        ],
      ),
    );
  }
}

/// A single post with its comments, opened from a notification.
class PostDetailScreen extends StatefulWidget {
  const PostDetailScreen({
    super.key,
    required this.postId,
    required this.user,
    required this.token,
  });

  final int postId;
  final User user;
  final String token;

  @override
  State<PostDetailScreen> createState() => _PostDetailScreenState();
}

class _PostDetailScreenState extends State<PostDetailScreen> {
  final _apiService = ApiService();
  late Future<Map<String, dynamic>> _postFuture;

  @override
  void initState() {
    super.initState();
    _postFuture = _apiService.postDetail(token: widget.token, postId: widget.postId);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Post')),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _postFuture,
        builder: (BuildContext context, AsyncSnapshot<Map<String, dynamic>> snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          final error = snapshot.error;
          if (error != null || (snapshot.data ?? const <String, dynamic>{}).isEmpty) {
            return _EmptyBlock(
              message: error is ApiException && error.statusCode == 404
                  ? 'This post is no longer available.'
                  : error == null
                      ? 'This post is no longer available.'
                      : friendlyErrorMessage(error),
            );
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: <Widget>[
              _PostTile(
                post: snapshot.data!,
                token: widget.token,
                currentUserId: widget.user.id,
                apiService: _apiService,
                showCommentsInitially: true,
              ),
            ],
          );
        },
      ),
    );
  }
}
