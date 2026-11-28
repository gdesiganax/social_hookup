import 'package:flutter_test/flutter_test.dart';
import 'package:testing/services/api_service.dart';

void main() {
  group('resolveMediaUrl against production', () {
    final api = ApiService(baseUri: Uri.parse('https://hookup.cobim.org/api/'));

    test('rebases uploads stored with a localhost host and folder prefix', () {
      // Exact value found in the production database; the old resolver kept
      // the /Hookup/ prefix and produced a 404.
      expect(
        api.resolveMediaUrl(
          'http://localhost/Hookup/assets/uploads/avatars/2026/10/f158afcaf70b52c9fcde821ee724ea925218.jpg',
        ),
        'https://hookup.cobim.org/assets/uploads/avatars/2026/10/f158afcaf70b52c9fcde821ee724ea925218.jpg',
      );
    });

    test('resolves relative upload paths', () {
      expect(
        api.resolveMediaUrl('assets/uploads/posts/2026/10/a.png'),
        'https://hookup.cobim.org/assets/uploads/posts/2026/10/a.png',
      );
      expect(
        api.resolveMediaUrl('/assets/uploads/posts/2026/10/a.png'),
        'https://hookup.cobim.org/assets/uploads/posts/2026/10/a.png',
      );
    });

    test('keeps external and already-correct URLs', () {
      expect(
        api.resolveMediaUrl('https://i.pravatar.cc/150?img=1'),
        'https://i.pravatar.cc/150?img=1',
      );
      expect(
        api.resolveMediaUrl(
          'https://hookup.cobim.org/assets/uploads/posts/2026/10/a.png',
        ),
        'https://hookup.cobim.org/assets/uploads/posts/2026/10/a.png',
      );
    });

    test('returns empty string for unusable values', () {
      expect(api.resolveMediaUrl(''), '');
      expect(api.resolveMediaUrl('   '), '');
      expect(api.resolveMediaUrl('javascript:alert(1)'), '');
      expect(api.resolveMediaUrl('file:///etc/passwd'), '');
    });
  });

  group('resolveMediaUrl against local development', () {
    final api = ApiService(baseUri: Uri.parse('http://127.0.0.1/Hookup/api/'));
    final emulator =
        ApiService(baseUri: Uri.parse('http://10.0.2.2/Hookup/api/'));

    test('keeps the local folder prefix for relative paths', () {
      expect(
        api.resolveMediaUrl('assets/uploads/posts/2026/10/a.png'),
        'http://127.0.0.1/Hookup/assets/uploads/posts/2026/10/a.png',
      );
    });

    test('maps localhost uploads to the emulator host', () {
      expect(
        emulator.resolveMediaUrl(
          'http://localhost/Hookup/assets/uploads/posts/2026/10/a.png',
        ),
        'http://10.0.2.2/Hookup/assets/uploads/posts/2026/10/a.png',
      );
    });
  });
}
