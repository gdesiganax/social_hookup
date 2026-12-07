import 'package:material_ui/material_ui.dart';

import '../models/paid_media.dart';
import '../services/api_service.dart';
import '../services/server_time.dart';
import '../widgets/app_network_image.dart';
import '../widgets/inline_video.dart';
import '../widgets/paid_media_widgets.dart';
import '../widgets/share_media_sheet.dart';

/// Every image and video the signed-in member uploaded (public and private),
/// like the media list on the website's profile page, with edit (caption,
/// visibility) and delete. Uses the existing profile_media API, which only
/// lets members see and change their own uploads.
class MyUploadsScreen extends StatefulWidget {
  const MyUploadsScreen({
    super.key,
    required this.token,
    this.apiService,
    this.pageSize = 20,
  });

  final String token;
  final ApiService? apiService;
  final int pageSize;

  @override
  State<MyUploadsScreen> createState() => _MyUploadsScreenState();
}

class _MyUploadsScreenState extends State<MyUploadsScreen> {
  late final ApiService _api = widget.apiService ?? ApiService();
  final _scroll = ScrollController();
  final List<Map<String, dynamic>> _items = <Map<String, dynamic>>[];
  final Set<int> _ids = <int>{};
  final Set<int> _busy = <int>{};
  int _offset = 0;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  String? _error;

  /// Selling rules for this member, loaded the first time they sell.
  SellerStatus? _seller;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.hasClients && _scroll.position.extentAfter < 400) {
        _loadMore();
      }
    });
    _reload();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  static int _id(Map<String, dynamic> row) => int.tryParse('${row['id'] ?? ''}') ?? 0;

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await _api.myProfileMedia(token: widget.token, limit: widget.pageSize);
      if (!mounted) {
        return;
      }
      setState(() {
        _items.clear();
        _ids.clear();
        _offset = 0;
        _addPage(page);
        _loading = false;
      });
    } on ApiException catch (error) {
      if (mounted) {
        setState(() {
          _error = error.message;
          _loading = false;
        });
      }
    }
  }

  void _addPage(List<Map<String, dynamic>> page) {
    _offset += page.length;
    _hasMore = page.length >= widget.pageSize;
    for (final row in page) {
      if (_ids.add(_id(row))) {
        _items.add(row);
      }
    }
    // The server orders by upload time only; uploads in the same second
    // come back in any order, so break ties by newest id for a stable list.
    _items.sort((Map<String, dynamic> a, Map<String, dynamic> b) {
      final byTime = '${b['created_at'] ?? ''}'.compareTo('${a['created_at'] ?? ''}');
      return byTime != 0 ? byTime : _id(b).compareTo(_id(a));
    });
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore) {
      return;
    }
    setState(() => _loadingMore = true);
    try {
      final page = await _api.myProfileMedia(token: widget.token, limit: widget.pageSize, offset: _offset);
      if (mounted) {
        setState(() => _addPage(page));
      }
    } on ApiException catch (error) {
      _show(error.message);
    } finally {
      if (mounted) {
        setState(() => _loadingMore = false);
      }
    }
  }

  void _show(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _share() async {
    final row = await showShareMediaSheet(context: context, apiService: _api, token: widget.token);
    if (row != null && mounted) {
      _show('Added to your uploads.');
      await _reload();
    }
  }

  Future<void> _edit(Map<String, dynamic> item) async {
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (_) => _EditUploadDialog(
        caption: '${item['caption'] ?? ''}',
        visibility: item['visibility'] == 'private' ? 'private' : 'public',
      ),
    );
    if (result == null || !mounted) {
      return;
    }
    final id = _id(item);
    setState(() => _busy.add(id));
    try {
      final updated = await _api.updateProfileMedia(
        token: widget.token,
        id: id,
        caption: result.$1,
        visibility: result.$2,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        final index = _items.indexWhere((Map<String, dynamic> r) => _id(r) == id);
        if (index >= 0) {
          _items[index] = <String, dynamic>{..._items[index], ...updated};
        }
      });
      _show('Upload updated.');
    } on ApiException catch (error) {
      _show(error.message);
    } finally {
      if (mounted) {
        setState(() => _busy.remove(id));
      }
    }
  }

  void _replace(int id, Map<String, dynamic> updated) {
    final index = _items.indexWhere((Map<String, dynamic> r) => _id(r) == id);
    if (index >= 0) {
      _items[index] = <String, dynamic>{..._items[index], ...updated};
    }
  }

  /// Verified members who accepted the ownership warning can price a
  /// private upload. Every rule is enforced again by the server.
  Future<void> _sell(Map<String, dynamic> item) async {
    final id = _id(item);
    setState(() => _busy.add(id));
    try {
      var status = _seller ?? await _api.sellerStatus(widget.token);
      _seller = status;
      if (!mounted) {
        return;
      }
      if (!status.available) {
        _show('Selling uploads is not available yet.');
        return;
      }
      if (!status.verified) {
        await showDialog<void>(
          context: context,
          builder: (BuildContext context) => AlertDialog(
            key: const Key('sell-needs-verification'),
            icon: const Icon(Icons.verified_user_outlined, color: Color(0xFFE91E63), size: 34),
            title: const Text('Verify your profile first'),
            content: Text(status.verificationStatus == 'pending'
                ? 'Your verification is still being reviewed. You can sell private uploads once it is approved.'
                : 'Only verified members can sell private uploads. Open your Profile and tap "Verify my profile" to submit your details.'),
            actions: <Widget>[
              FilledButton(onPressed: () => Navigator.of(context).pop(), child: const Text('OK')),
            ],
          ),
        );
        return;
      }
      if (!status.acknowledged) {
        final accepted = await showContentOwnershipWarning(
          context,
          commissionPercent: status.commissionPercent,
          accessDays: status.accessDays,
        );
        if (!accepted || !mounted) {
          return;
        }
        status = await _api.acknowledgePaidMediaTerms(token: widget.token, termsVersion: status.termsVersion);
        _seller = status;
        if (!mounted) {
          return;
        }
      }
      final price = await showSetPriceDialog(context, status: status, currentPrice: _price(item));
      if (price == null || !mounted) {
        return;
      }
      final updated = await _api.setMediaPrice(token: widget.token, id: id, price: price);
      if (mounted) {
        setState(() => _replace(id, updated));
        _show('Now selling for ${formatNaira(price)}. Buyers get ${status.accessDays} days of access; '
            'your earnings are released ${status.accessDays} days after each sale.');
      }
    } on ApiException catch (error) {
      _show(error.message);
    } finally {
      if (mounted) {
        setState(() => _busy.remove(id));
      }
    }
  }

  Future<void> _stopSelling(Map<String, dynamic> item) async {
    final id = _id(item);
    setState(() => _busy.add(id));
    try {
      final updated = await _api.setMediaPrice(token: widget.token, id: id, price: null);
      if (mounted) {
        setState(() => _replace(id, updated));
        _show('No longer for sale. It stays private. Members who already paid keep access until it expires.');
      }
    } on ApiException catch (error) {
      _show(error.message);
    } finally {
      if (mounted) {
        setState(() => _busy.remove(id));
      }
    }
  }

  static double? _price(Map<String, dynamic> item) => double.tryParse('${item['price'] ?? ''}');

  Future<void> _delete(Map<String, dynamic> item) async {
    final isVideo = item['media_type'] == 'video';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text('Delete this ${isVideo ? 'video' : 'photo'}?'),
        content: Text('It will be removed from your profile${isVideo ? ' and from Recent Videos' : ''}. '
            '${item['is_protected'] == true ? 'Members who bought it and still have access will be refunded in full, '
                'and your pending earnings from them are cancelled. ' : ''}'
            'This cannot be undone.'),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          FilledButton(
            key: const Key('confirm-delete-upload'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    final id = _id(item);
    setState(() => _busy.add(id));
    try {
      final refunded = await _api.deleteProfileMedia(token: widget.token, id: id);
      if (!mounted) {
        return;
      }
      setState(() {
        _items.removeWhere((Map<String, dynamic> r) => _id(r) == id);
        _ids.remove(id);
        // One fewer row on the server: keep the next page's offset right.
        _offset = _offset > 0 ? _offset - 1 : 0;
      });
      _show('${isVideo ? 'Video' : 'Photo'} deleted.'
          '${refunded > 0 ? ' $refunded buyer${refunded == 1 ? ' was' : 's were'} refunded.' : ''}');
    } on ApiException catch (error) {
      _show(error.message);
    } finally {
      if (mounted) {
        setState(() => _busy.remove(id));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('My Uploads'),
        actions: <Widget>[
          IconButton(
            key: const Key('my-uploads-share'),
            tooltip: 'Share a photo or video',
            onPressed: _share,
            icon: const Icon(Icons.add_photo_alternate_outlined),
          ),
          IconButton(tooltip: 'Refresh', onPressed: _reload, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: _body(),
    );
  }

  Widget _body() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final error = _error;
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(error, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              OutlinedButton(onPressed: _reload, child: const Text('Try again')),
            ],
          ),
        ),
      );
    }
    if (_items.isEmpty) {
      return RefreshIndicator(
        onRefresh: _reload,
        child: ListView(
          children: <Widget>[
            const SizedBox(height: 120),
            const Icon(Icons.photo_library_outlined, size: 48, color: Color(0xFF6B5961)),
            const SizedBox(height: 12),
            const Center(
              child: Text('You have not uploaded any photos or videos yet.',
                  textAlign: TextAlign.center, style: TextStyle(color: Color(0xFF6B5961))),
            ),
            const SizedBox(height: 16),
            Center(
              child: FilledButton.icon(
                onPressed: _share,
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: const Text('Share a photo or video'),
              ),
            ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _reload,
      child: ListView.builder(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        itemCount: _items.length + 1,
        itemBuilder: (BuildContext context, int index) {
          if (index == _items.length) {
            return Padding(
              padding: const EdgeInsets.all(16),
              child: Center(
                child: _loadingMore
                    ? const CircularProgressIndicator(key: Key('my-uploads-loading-more'))
                    : Text(
                        '${_items.length} upload${_items.length == 1 ? '' : 's'}',
                        style: const TextStyle(color: Color(0xFF6B5961)),
                      ),
              ),
            );
          }
          final item = _items[index];
          return _UploadCard(
            key: ValueKey<int>(_id(item)),
            item: item,
            mediaUrl: _api.resolveMediaUrl('${item['media_url'] ?? ''}'),
            busy: _busy.contains(_id(item)),
            onEdit: () => _edit(item),
            onDelete: () => _delete(item),
            onSell: () => _sell(item),
            onStopSelling: () => _stopSelling(item),
            protectedMedia: item['is_protected'] == true
                ? ProtectedMedia(
                    apiService: _api,
                    token: widget.token,
                    mediaId: _id(item),
                    isVideo: item['media_type'] == 'video',
                  )
                : null,
          );
        },
      ),
    );
  }
}

class _UploadCard extends StatelessWidget {
  const _UploadCard({
    super.key,
    required this.item,
    required this.mediaUrl,
    required this.busy,
    required this.onEdit,
    required this.onDelete,
    this.onSell,
    this.onStopSelling,
    this.protectedMedia,
  });

  final Map<String, dynamic> item;
  final String mediaUrl;
  final bool busy;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback? onSell;
  final VoidCallback? onStopSelling;

  /// Shown instead of [mediaUrl] for files in protected (paid) storage.
  final Widget? protectedMedia;

  @override
  Widget build(BuildContext context) {
    final id = item['id'];
    final isVideo = item['media_type'] == 'video';
    final caption = '${item['caption'] ?? ''}'.trim();
    final isPrivate = item['visibility'] == 'private';
    final uploaded = parseServerTime(item['created_at']);
    final price = double.tryParse('${item['price'] ?? ''}');
    final moderation = '${item['moderation_status'] ?? 'active'}';
    final protectedMedia = this.protectedMedia;
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (protectedMedia != null)
            protectedMedia
          else if (isVideo)
            InlineVideo(url: mediaUrl)
          else
            AspectRatio(aspectRatio: 4 / 3, child: AppNetworkImage(url: mediaUrl)),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 4, 8),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        caption.isEmpty ? (isVideo ? 'Video' : 'Image') : caption,
                        key: Key('upload-caption-$id'),
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: <Widget>[
                          Chip(
                            key: Key('upload-visibility-$id'),
                            visualDensity: VisualDensity.compact,
                            avatar: Icon(isPrivate ? Icons.lock_outline : Icons.public, size: 16),
                            label: Text(isPrivate ? 'Private' : 'Public'),
                          ),
                          if (price != null)
                            Chip(
                              key: Key('upload-price-$id'),
                              visualDensity: VisualDensity.compact,
                              backgroundColor: const Color(0xFFFCE4EC),
                              avatar: const Icon(Icons.sell_outlined, size: 16, color: Color(0xFFE91E63)),
                              label: Text('For sale - ${formatNaira(price)}'),
                            ),
                          if (moderation != 'active')
                            Chip(
                              key: Key('upload-moderation-$id'),
                              visualDensity: VisualDensity.compact,
                              backgroundColor: const Color(0xFFFDECEA),
                              avatar: const Icon(Icons.flag_outlined, size: 16, color: Color(0xFFB3261E)),
                              label: Text(moderation == 'removed' ? 'Removed by moderators' : 'Under review'),
                            ),
                          if (uploaded != null)
                            Text(formatDateTime(uploaded),
                                style: const TextStyle(fontSize: 12, color: Color(0xFF6B5961))),
                        ],
                      ),
                    ],
                  ),
                ),
                if (busy)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                  )
                else
                  PopupMenuButton<String>(
                    key: Key('upload-menu-$id'),
                    tooltip: 'Edit, sell or delete',
                    onSelected: (String value) {
                      switch (value) {
                        case 'edit':
                          onEdit();
                        case 'sell':
                          onSell?.call();
                        case 'stop':
                          onStopSelling?.call();
                        default:
                          onDelete();
                      }
                    },
                    itemBuilder: (_) => <PopupMenuEntry<String>>[
                      const PopupMenuItem<String>(
                        value: 'edit',
                        child: ListTile(leading: Icon(Icons.edit_outlined), title: Text('Edit')),
                      ),
                      // Only private uploads can be sold; keeping them free is the default.
                      if (isPrivate && moderation == 'active' && onSell != null)
                        PopupMenuItem<String>(
                          key: Key('upload-sell-$id'),
                          value: 'sell',
                          child: ListTile(
                            leading: const Icon(Icons.sell_outlined),
                            title: Text(price == null ? 'Sell this upload' : 'Change price'),
                          ),
                        ),
                      if (price != null && onStopSelling != null)
                        PopupMenuItem<String>(
                          key: Key('upload-stop-selling-$id'),
                          value: 'stop',
                          child: const ListTile(leading: Icon(Icons.money_off), title: Text('Stop selling')),
                        ),
                      const PopupMenuItem<String>(
                        value: 'delete',
                        child: ListTile(leading: Icon(Icons.delete_outline), title: Text('Delete')),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Caption (180 characters, as on the website) and visibility.
class _EditUploadDialog extends StatefulWidget {
  const _EditUploadDialog({required this.caption, required this.visibility});

  final String caption;
  final String visibility;

  @override
  State<_EditUploadDialog> createState() => _EditUploadDialogState();
}

class _EditUploadDialogState extends State<_EditUploadDialog> {
  late final TextEditingController _caption = TextEditingController(text: widget.caption);
  late String _visibility = widget.visibility;

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Edit upload'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              key: const Key('edit-upload-caption'),
              controller: _caption,
              maxLength: 180,
              decoration: const InputDecoration(labelText: 'Caption', border: OutlineInputBorder()),
            ),
            DropdownButtonFormField<String>(
              key: const Key('edit-upload-visibility'),
              initialValue: _visibility,
              decoration: const InputDecoration(labelText: 'Visibility', border: OutlineInputBorder()),
              items: const <DropdownMenuItem<String>>[
                DropdownMenuItem<String>(value: 'public', child: Text('Public')),
                DropdownMenuItem<String>(value: 'private', child: Text('Private')),
              ],
              onChanged: (String? v) => setState(() => _visibility = v ?? 'public'),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(
          key: const Key('save-upload'),
          onPressed: () => Navigator.of(context).pop((_caption.text.trim(), _visibility)),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
