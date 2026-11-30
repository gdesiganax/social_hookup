import 'package:material_ui/material_ui.dart';

import '../services/api_service.dart';
import '../services/post_media_picker.dart';

/// Opens the share sheet as a modal bottom sheet. Returns the created
/// profile_media row, or null when closed.
Future<Map<String, dynamic>?> showShareMediaSheet({
  required BuildContext context,
  required ApiService apiService,
  required String token,
  Future<PickedPostImage?> Function()? pickImage,
  Future<PickedPostImage?> Function()? pickVideo,
}) {
  return showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    // Keeps the sheet below the status bar on short screens.
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => ShareMediaSheet(
      apiService: apiService,
      token: token,
      pickImage: pickImage,
      pickVideo: pickVideo,
    ),
  );
}

/// Share a photo or short video on your profile: the app version of the
/// website's profile media form (same upload checks, caption and visibility).
/// Pops with the created profile_media row, or null when closed.
class ShareMediaSheet extends StatefulWidget {
  const ShareMediaSheet({
    super.key,
    required this.apiService,
    required this.token,
    this.pickImage,
    this.pickVideo,
  });

  final ApiService apiService;
  final String token;
  final Future<PickedPostImage?> Function()? pickImage;
  final Future<PickedPostImage?> Function()? pickVideo;

  @override
  State<ShareMediaSheet> createState() => _ShareMediaSheetState();
}

class _ShareMediaSheetState extends State<ShareMediaSheet> {
  final _captionController = TextEditingController();
  PickedPostImage? _file;
  bool _isVideo = false;
  String _visibility = 'public';
  bool _uploading = false;
  String? _error;

  @override
  void dispose() {
    _captionController.dispose();
    super.dispose();
  }

  Future<void> _pick({required bool video}) async {
    if (_uploading) {
      return;
    }
    try {
      final picked = await (video
          ? (widget.pickVideo ?? pickProfileVideo)
          : (widget.pickImage ?? pickPostImage))();
      if (picked == null || !mounted) {
        return;
      }
      final tooBig = video
          ? picked.bytes.length > kMaxVideoBytes
          : picked.bytes.length > 8 * 1024 * 1024;
      setState(() {
        _file = tooBig ? null : picked;
        _isVideo = video;
        _error = tooBig
            ? (video
                ? 'Videos must be 50MB or smaller.'
                : 'Images must be 8MB or smaller.')
            : null;
      });
    } catch (error) {
      debugPrint('Media picker failed: $error');
      if (mounted) {
        setState(() => _error = 'Could not open that file. Try another one.');
      }
    }
  }

  Future<void> _upload() async {
    final file = _file;
    if (file == null || _uploading) {
      return;
    }
    setState(() {
      _uploading = true;
      _error = null;
    });
    try {
      final row = await widget.apiService.uploadProfileMedia(
        token: widget.token,
        bytes: file.bytes,
        filename: file.name,
        mimeType: file.mimeType,
        caption: _captionController.text,
        visibility: _visibility,
      );
      if (mounted) {
        Navigator.of(context).pop(row);
      }
    } on ApiException catch (error) {
      if (mounted) {
        setState(() {
          _uploading = false;
          _error = error.message;
        });
      }
    }
  }

  static String _size(int bytes) => bytes >= 1024 * 1024
      ? '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB'
      : '${(bytes / 1024).ceil()} KB';

  @override
  Widget build(BuildContext context) {
    final file = _file;
    final media = MediaQuery.of(context);
    // Smaller preview on short screens so the fields fit.
    final previewHeight = (media.size.height * 0.25).clamp(90.0, 180.0);
    // Layout: the fields scroll; the submit button (and any error) is pinned
    // underneath, above the keyboard and the phone's navigation bar, so it is
    // always visible whatever the screen size.
    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Flexible(
              child: SingleChildScrollView(
                key: const Key('share-form-scroll'),
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: _fields(context, file, previewHeight),
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        _error!,
                        key: const Key('share-error'),
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error),
                      ),
                    ),
                  FilledButton.icon(
                    key: const Key('share-upload'),
                    onPressed: file == null || _uploading ? null : _upload,
                    style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(48)),
                    icon: _uploading
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.cloud_upload_outlined),
                    label: Text(_uploading
                        ? 'Uploading...'
                        : file == null
                            ? 'Choose a photo or video'
                            : 'Share ${_isVideo ? 'video' : 'photo'}'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _fields(
      BuildContext context, PickedPostImage? file, double previewHeight) {
    return <Widget>[
      Row(
        children: <Widget>[
          const Icon(Icons.add_photo_alternate_outlined,
              color: Color(0xFFE91E63)),
          const SizedBox(width: 8),
          Expanded(
            child: Text('Share a photo or video',
                style: Theme.of(context).textTheme.titleLarge),
          ),
        ],
      ),
      const SizedBox(height: 6),
      const Text(
        'Adds it to your profile. Public videos also appear in Recent Videos for 24 hours.',
        style: TextStyle(color: Color(0xFF6B5961)),
      ),
      const SizedBox(height: 14),
      Row(
        children: <Widget>[
          Expanded(
            child: OutlinedButton.icon(
              key: const Key('share-pick-photo'),
              onPressed: _uploading ? null : () => _pick(video: false),
              icon: const Icon(Icons.photo_outlined),
              label: const Text('Photo'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: OutlinedButton.icon(
              key: const Key('share-pick-video'),
              onPressed: _uploading ? null : () => _pick(video: true),
              icon: const Icon(Icons.videocam_outlined),
              label: const Text('Video'),
            ),
          ),
        ],
      ),
      if (file != null) ...<Widget>[
        const SizedBox(height: 12),
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: _isVideo
              ? Container(
                  key: const Key('share-video-preview'),
                  height: previewHeight.clamp(90.0, 140.0),
                  color: const Color(0xFF24141B),
                  alignment: Alignment.center,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      const Icon(Icons.play_circle_fill,
                          color: Colors.white, size: 48),
                      const SizedBox(height: 6),
                      Text(
                        '${file.name} - ${_size(file.bytes.length)}',
                        style: const TextStyle(
                            color: Colors.white70, fontSize: 12),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                )
              : Image.memory(
                  file.bytes,
                  key: const Key('share-photo-preview'),
                  height: previewHeight,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const SizedBox(
                    height: 80,
                    child: Center(child: Text('Preview not available')),
                  ),
                ),
        ),
      ],
      const SizedBox(height: 12),
      TextField(
        key: const Key('share-caption'),
        controller: _captionController,
        enabled: !_uploading,
        maxLength: 180,
        decoration: const InputDecoration(
          labelText: 'Caption (optional)',
          border: OutlineInputBorder(),
        ),
      ),
      DropdownButtonFormField<String>(
        key: const Key('share-visibility'),
        initialValue: _visibility,
        decoration: const InputDecoration(
          labelText: 'Visibility',
          border: OutlineInputBorder(),
        ),
        items: const <DropdownMenuItem<String>>[
          DropdownMenuItem<String>(value: 'public', child: Text('Public')),
          DropdownMenuItem<String>(value: 'private', child: Text('Private')),
        ],
        onChanged: _uploading
            ? null
            : (String? v) => setState(() => _visibility = v ?? 'public'),
      ),
    ];
  }
}
