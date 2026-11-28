import 'package:material_ui/material_ui.dart';

/// Network image with a loading indicator and a fallback for empty URLs,
/// broken links (404) and network failures.
class AppNetworkImage extends StatelessWidget {
  const AppNetworkImage({
    super.key,
    required this.url,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.fallback,
    this.showProgress = true,
  });

  final String url;
  final BoxFit fit;
  final double? width;
  final double? height;
  final Widget? fallback;
  final bool showProgress;

  static final Set<String> _loggedFailures = <String>{};

  Widget _fallback() {
    return SizedBox(
      width: width,
      height: height,
      child: fallback ??
          Container(
            color: const Color(0xFFF1E7EC),
            alignment: Alignment.center,
            child: const Icon(Icons.broken_image, color: Color(0xFFE91E63)),
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) {
      return _fallback();
    }

    return Image.network(
      trimmed,
      fit: fit,
      width: width,
      height: height,
      loadingBuilder: (
        BuildContext context,
        Widget child,
        ImageChunkEvent? progress,
      ) {
        if (progress == null) {
          return child;
        }
        if (!showProgress) {
          return _fallback();
        }
        final expected = progress.expectedTotalBytes;
        return SizedBox(
          width: width,
          height: height,
          child: Center(
            child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                value: expected == null || expected == 0
                    ? null
                    : progress.cumulativeBytesLoaded / expected,
              ),
            ),
          ),
        );
      },
      errorBuilder: (BuildContext context, Object error, StackTrace? stack) {
        // Log each failing URL once so broken uploads are diagnosable without
        // flooding the console on every rebuild.
        if (_loggedFailures.add(trimmed)) {
          debugPrint('AppNetworkImage: failed to load $trimmed ($error)');
        }
        return _fallback();
      },
    );
  }
}

/// Circular avatar backed by [AppNetworkImage] with a person-icon fallback.
class AppAvatarImage extends StatelessWidget {
  const AppAvatarImage({
    super.key,
    required this.url,
    required this.radius,
  });

  final String url;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final size = radius * 2;
    final placeholder = Container(
      width: size,
      height: size,
      color: const Color(0xFFEAD9E1),
      alignment: Alignment.center,
      child: Icon(Icons.person, size: radius, color: const Color(0xFF9B5A76)),
    );

    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: AppNetworkImage(
          url: url,
          width: size,
          height: size,
          fallback: placeholder,
          showProgress: false,
        ),
      ),
    );
  }
}

@visibleForTesting
void resetAppNetworkImageLog() => AppNetworkImage._loggedFailures.clear();
