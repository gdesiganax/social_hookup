import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

/// Plays the video in place. Nothing is downloaded until the member taps
/// play, which keeps the feed light on mobile data.
class InlineVideo extends StatefulWidget {
  const InlineVideo({super.key, required this.url});

  final String url;

  @override
  State<InlineVideo> createState() => _InlineVideoState();
}

class _InlineVideoState extends State<InlineVideo> {
  VideoPlayerController? _controller;
  bool _starting = false;
  bool _failed = false;

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    final controller = _controller;
    if (controller != null) {
      setState(() {
        controller.value.isPlaying ? controller.pause() : controller.play();
      });
      return;
    }
    if (_starting) {
      return;
    }
    setState(() {
      _starting = true;
      _failed = false;
    });
    final created = VideoPlayerController.networkUrl(Uri.parse(widget.url));
    try {
      await created.initialize();
      await created.setLooping(true);
      await created.play();
      created.addListener(() {
        if (mounted) {
          setState(() {});
        }
      });
      if (!mounted) {
        await created.dispose();
        return;
      }
      setState(() {
        _controller = created;
        _starting = false;
      });
    } catch (error) {
      debugPrint('Video failed: $error');
      // Not awaited: a player that never started can wait forever on dispose.
      unawaited(created.dispose().catchError((Object _) {}));
      if (mounted) {
        setState(() {
          _starting = false;
          _failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final ready = controller != null && controller.value.isInitialized;
    return GestureDetector(
      key: const Key('inline-video'),
      onTap: _toggle,
      child: AspectRatio(
        aspectRatio: ready ? controller.value.aspectRatio : 16 / 9,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            Container(color: const Color(0xFF24141B)),
            if (ready) VideoPlayer(controller),
            if (!ready || !controller.value.isPlaying)
              Center(
                child: _starting
                    ? const CircularProgressIndicator(color: Colors.white)
                    : Icon(
                        _failed ? Icons.error_outline : Icons.play_circle_fill,
                        color: Colors.white,
                        size: 56,
                      ),
              ),
            if (_failed)
              const Positioned(
                left: 0,
                right: 0,
                bottom: 12,
                child: Text(
                  'Could not play this video. Tap to try again.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
