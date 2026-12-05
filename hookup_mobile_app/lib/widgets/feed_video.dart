import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

/// Full-screen video for a swipe feed. It loads and plays while [active]
/// (the page on screen) and pauses when swiped away. Tap to pause or resume.
class FeedVideo extends StatefulWidget {
  const FeedVideo({super.key, required this.url, required this.active});

  final String url;
  final bool active;

  @override
  State<FeedVideo> createState() => _FeedVideoState();
}

class _FeedVideoState extends State<FeedVideo> {
  VideoPlayerController? _controller;
  bool _starting = false;
  bool _failed = false;

  /// The member paused this video; don't resume it on rebuilds.
  bool _userPaused = false;

  /// Bumped whenever a load is abandoned, so a late initialize is discarded.
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    if (widget.active) {
      _start();
    }
  }

  @override
  void didUpdateWidget(FeedVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _release();
      _failed = false;
    }
    if (widget.active && !oldWidget.active) {
      _userPaused = false;
    }
    if (widget.active) {
      final controller = _controller;
      if (controller == null) {
        if (!_starting && !_failed) {
          _start();
        }
      } else if (!_userPaused && !controller.value.isPlaying) {
        controller.play();
      }
    } else {
      _controller?.pause();
    }
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  void _onTick() {
    if (mounted) {
      setState(() {});
    }
  }

  void _release() {
    _generation++;
    _starting = false;
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      controller.removeListener(_onTick);
      // Not awaited: a player that never started can wait forever on dispose.
      unawaited(controller.dispose().catchError((Object _) {}));
    }
  }

  Future<void> _start() async {
    final generation = ++_generation;
    _starting = true;
    _failed = false;
    final created = VideoPlayerController.networkUrl(Uri.parse(widget.url));
    try {
      await created.initialize();
      await created.setLooping(true);
      if (!mounted || generation != _generation) {
        unawaited(created.dispose().catchError((Object _) {}));
        return;
      }
      created.addListener(_onTick);
      setState(() {
        _controller = created;
        _starting = false;
      });
      if (widget.active && !_userPaused) {
        await created.play();
      }
    } catch (error) {
      debugPrint('Video failed: $error');
      unawaited(created.dispose().catchError((Object _) {}));
      if (mounted && generation == _generation) {
        setState(() {
          _starting = false;
          _failed = true;
        });
      }
    }
  }

  void _toggle() {
    final controller = _controller;
    if (controller == null) {
      if (!_starting) {
        _userPaused = false;
        _start();
        setState(() {});
      }
      return;
    }
    setState(() {
      if (controller.value.isPlaying) {
        _userPaused = true;
        controller.pause();
      } else {
        _userPaused = false;
        controller.play();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final ready = controller != null && controller.value.isInitialized;
    final size = ready ? controller.value.size : Size.zero;
    final hasSize = size.width > 0 && size.height > 0;
    final playing = ready && controller.value.isPlaying;
    final buffering = _starting || (playing && controller.value.isBuffering);

    return GestureDetector(
      key: const Key('feed-video'),
      behavior: HitTestBehavior.opaque,
      onTap: _toggle,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          const ColoredBox(color: Colors.black),
          if (ready && hasSize)
            ClipRect(
              child: FittedBox(
                // Portrait clips fill the phone; landscape ones fit inside it.
                fit: size.width < size.height ? BoxFit.cover : BoxFit.contain,
                child: SizedBox(
                  width: size.width,
                  height: size.height,
                  child: VideoPlayer(controller),
                ),
              ),
            ),
          if (buffering)
            const Center(child: CircularProgressIndicator(color: Colors.white))
          else if (!playing)
            Center(
              child: Icon(
                _failed ? Icons.error_outline : Icons.play_arrow_rounded,
                color: Colors.white.withValues(alpha: 0.9),
                size: 76,
              ),
            ),
          if (_failed)
            const Align(
              alignment: Alignment(0, 0.25),
              child: Text(
                'Could not play this video. Tap to try again.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white70),
              ),
            ),
          if (ready)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: VideoProgressIndicator(
                controller,
                allowScrubbing: true,
                padding: const EdgeInsets.only(top: 8),
                colors: const VideoProgressColors(
                  playedColor: Color(0xFFE91E63),
                  bufferedColor: Colors.white38,
                  backgroundColor: Colors.white12,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
