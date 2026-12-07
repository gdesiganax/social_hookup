import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/location_catalog.dart';
import '../models/paid_media.dart';
import '../models/profile.dart';
import '../models/user.dart';
import '../services/api_service.dart';
import '../services/post_media_picker.dart';
import 'my_uploads_screen.dart';
import '../widgets/location_picker.dart';
import '../widgets/profile_verification.dart';
import '../widgets/profile_status.dart';
import '../widgets/shell_menu.dart';

/// Choices and limits shared with the website's profile form (profile.php /
/// actions/update_profile.php), so both platforms accept the same data.
const Map<String, String> kGenderOptions = <String, String>{
  'female': 'Female',
  'male': 'Male',
  'non_binary': 'Non-binary',
};
const Map<String, String> kLookingForOptions = <String, String>{
  'female': 'Women',
  'male': 'Men',
  'everyone': 'Everyone',
};
const Map<String, String> kVisibilityOptions = <String, String>{
  'public': 'Everyone',
  'matches': 'Matched users only',
  'private': 'Only me',
};

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({
    super.key,
    required this.user,
    required this.token,
    this.apiService,
    this.pickImage,
    this.pickLocation,
  });

  final User user;
  final String token;
  final ApiService? apiService;

  /// Opens the photo picker; defaults to the gallery picker used for posts.
  final Future<PickedPostImage?> Function()? pickImage;

  /// Opens the location picker; defaults to the shared country / state / LGA
  /// dialog. Replaceable in tests.
  final Future<LocationSelection?> Function(
    BuildContext context,
    LocationCatalog catalog,
    LocationSelection? initial,
  )? pickLocation;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late final ApiService _apiService = widget.apiService ?? ApiService();
  final _formKey = GlobalKey<FormState>();
  final _displayNameController = TextEditingController();
  final _usernameController = TextEditingController();
  final _ageController = TextEditingController();
  final _cityController = TextEditingController();
  final _avatarUrlController = TextEditingController();
  final _bioController = TextEditingController();
  late Future<Profile?> _profileFuture;
  bool _saving = false;

  String? _gender;
  String _lookingFor = 'everyone';
  String _visibility = 'public';

  /// Location (state / LGA). null catalog = not available on this server.
  LocationCatalog? _catalog;
  LocationSelection? _location;
  LocationSelection? _savedLocation;

  /// Interests: everything available, and the ids this member picked.
  List<Map<String, dynamic>> _interests = const <Map<String, dynamic>>[];
  Set<int> _selectedInterests = <int>{};
  Set<int> _savedInterests = <int>{};

  /// New photo chosen but not uploaded yet (shown as a preview).
  PickedPostImage? _newPhoto;
  bool _uploadingPhoto = false;
  String? _photoError;

  /// Identity verification (null = never submitted) and selling rules.
  VerificationInfo? _verification;
  bool _verificationLoading = true;
  SellerStatus? _sellerStatus;

  /// null until loaded (or when the server has no wallet privacy setting).
  bool? _showWalletBalance;
  bool _savingWalletPrivacy = false;

  @override
  void initState() {
    super.initState();
    _profileFuture = _loadProfile();
    _loadVerification();
    _loadWalletPrivacy();
    _loadLocation();
    _loadInterests();
  }

  Future<void> _loadWalletPrivacy() async {
    try {
      final wallet = await _apiService.myWallet(widget.token);
      if (mounted && wallet.containsKey('show_wallet_balance')) {
        setState(() => _showWalletBalance = wallet['show_wallet_balance'] == true);
      }
    } on ApiException catch (error) {
      debugPrint('Wallet privacy unavailable: $error');
    }
  }

  Future<void> _loadVerification() async {
    try {
      final verification = await _apiService.myVerification(widget.token);
      if (mounted) {
        setState(() => _verification = verification);
      }
    } on ApiException catch (error) {
      debugPrint('Verification unavailable: $error');
    } finally {
      if (mounted) {
        setState(() => _verificationLoading = false);
      }
    }
    try {
      final seller = await _apiService.sellerStatus(widget.token);
      if (mounted) {
        setState(() => _sellerStatus = seller);
      }
    } on ApiException catch (error) {
      debugPrint('Seller status unavailable: $error');
    }
  }

  Future<void> _openVerification() async {
    final submitted = await showVerificationSheet(
      context: context,
      apiService: _apiService,
      token: widget.token,
      previous: _verification,
      defaultCity: _cityController.text.trim(),
      pickDocument: widget.pickImage,
    );
    if (submitted != null && mounted) {
      setState(() => _verification = submitted);
      _showMessage('Verification submitted. An admin will review your NIN document.');
    }
  }

  void _openUploads() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MyUploadsScreen(token: widget.token, apiService: _apiService),
      ),
    );
  }

  Future<void> _loadLocation() async {
    try {
      final catalog = await _apiService.locationCatalog();
      final mine = await _apiService.myLocation(widget.token);
      if (mounted) {
        setState(() {
          _catalog = catalog;
          _location = mine;
          _savedLocation = mine;
        });
      }
    } on ApiException catch (error) {
      debugPrint('Locations unavailable: $error');
    }
  }

  Future<void> _loadInterests() async {
    try {
      final all = await _apiService.interestCatalog();
      final mine = await _apiService.myInterestNames(widget.token);
      final ids = <int>{
        for (final interest in all)
          if (mine.contains('${interest['name']}')) _interestId(interest),
      };
      if (mounted) {
        setState(() {
          _interests = all;
          _selectedInterests = ids;
          _savedInterests = Set<int>.of(ids);
        });
      }
    } on ApiException catch (error) {
      debugPrint('Interests unavailable: $error');
    }
  }

  static int _interestId(Map<String, dynamic> interest) =>
      int.tryParse('${interest['id'] ?? ''}') ?? 0;

  Future<void> _setWalletPrivacy(bool visible) async {
    final previous = _showWalletBalance;
    setState(() {
      _showWalletBalance = visible;
      _savingWalletPrivacy = true;
    });
    try {
      final saved = await _apiService.setWalletBalanceVisible(
        token: widget.token,
        visible: visible,
      );
      if (mounted) {
        setState(() => _showWalletBalance = saved);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(saved
              ? 'Your wallet balance is now visible on your profile.'
              : 'Your wallet balance is now hidden from other members.'),
        ));
      }
    } on ApiException catch (error) {
      if (mounted) {
        setState(() => _showWalletBalance = previous);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    } finally {
      if (mounted) {
        setState(() => _savingWalletPrivacy = false);
      }
    }
  }

  @override
  void dispose() {
    _displayNameController.dispose();
    _usernameController.dispose();
    _ageController.dispose();
    _cityController.dispose();
    _avatarUrlController.dispose();
    _bioController.dispose();
    super.dispose();
  }

  Future<Profile?> _loadProfile() async {
    final mine = await _apiService.myProfile(widget.token);

    if (mine != null) {
      _displayNameController.text = mine.displayName;
      _usernameController.text = mine.username;
      _ageController.text = mine.age.toString();
      _cityController.text = mine.city;
      _avatarUrlController.text = mine.avatarUrl;
      _bioController.text = mine.bio;
      _gender = kGenderOptions.containsKey(mine.gender) ? mine.gender : null;
      _lookingFor = kLookingForOptions.containsKey(mine.lookingFor) ? mine.lookingFor : 'everyone';
      final visibility = mine.profileVisibility ?? 'public';
      _visibility = kVisibilityOptions.containsKey(visibility) ? visibility : 'public';
    }

    return mine;
  }

  Future<void> _choosePhoto() async {
    if (_saving) {
      return;
    }
    try {
      final picked = await (widget.pickImage ?? pickPostImage)();
      if (picked == null || !mounted) {
        return;
      }
      setState(() {
        _newPhoto = picked;
        _photoError = null;
      });
    } catch (error) {
      debugPrint('Photo picker failed: $error');
      if (mounted) {
        setState(() => _photoError = 'Could not open that photo. Try another one.');
      }
    }
  }

  void _discardPhoto() {
    setState(() {
      _newPhoto = null;
      _photoError = null;
    });
  }

  Future<void> _chooseLocation() async {
    final catalog = _catalog;
    if (catalog == null || _saving) {
      return;
    }
    final pick = widget.pickLocation ??
        (BuildContext context, LocationCatalog catalog, LocationSelection? initial) => showLocationPicker(
              context: context,
              catalog: catalog,
              title: 'My location',
              description: 'Used to show you posts shared with your state or LGA.',
              initial: initial,
              requireRegion: true,
              confirmLabel: 'Done',
            );
    final selection = await pick(context, catalog, _location);
    if (selection != null && mounted) {
      setState(() => _location = selection);
    }
  }

  /// Uploads the chosen photo. Returns false (and keeps the preview so the
  /// member can retry) when the upload fails.
  Future<bool> _uploadPhoto(PickedPostImage photo) async {
    setState(() {
      _uploadingPhoto = true;
      _photoError = null;
    });
    try {
      await _apiService.uploadAvatar(
        token: widget.token,
        bytes: photo.bytes,
        filename: photo.name,
        mimeType: photo.mimeType,
      );
      if (mounted) {
        setState(() => _newPhoto = null);
      }
      return true;
    } on ApiException catch (error) {
      if (mounted) {
        setState(() => _photoError = 'Photo not uploaded: ${error.message}');
      }
      return false;
    } finally {
      if (mounted) {
        setState(() => _uploadingPhoto = false);
      }
    }
  }

  static bool _sameLocation(LocationSelection? a, LocationSelection? b) =>
      a?.countryCode == b?.countryCode && a?.region == b?.region && a?.locality == b?.locality;

  Future<void> _save() async {
    if (_saving) {
      return;
    }
    if (!(_formKey.currentState?.validate() ?? false)) {
      _showMessage('Please complete your profile with valid details.');
      return;
    }

    setState(() => _saving = true);
    try {
      final username = _usernameController.text.trim();
      if (await _apiService.usernameTaken(
        token: widget.token,
        username: username,
        exceptUserId: widget.user.id,
      )) {
        _showMessage('That username is already taken.');
        return;
      }

      final photo = _newPhoto;
      final uploadedPhoto = photo != null;
      if (photo != null && !await _uploadPhoto(photo)) {
        _showMessage('Profile not saved: the photo upload failed. Try again.');
        return;
      }

      await _apiService.updateProfile(
        token: widget.token,
        userId: widget.user.id,
        values: <String, dynamic>{
          'display_name': _displayNameController.text.trim(),
          'username': username,
          'age': int.parse(_ageController.text.trim()),
          'city': _cityController.text.trim(),
          'gender': _gender,
          'looking_for': _lookingFor,
          'profile_visibility': _visibility,
          'bio': _bioController.text.trim(),
          // As on the website, an uploaded photo replaces the avatar URL.
          if (!uploadedPhoto) 'avatar_url': _avatarUrlController.text.trim(),
        },
      );

      final problems = <String>[];
      final location = _location;
      if (_catalog != null && location != null && !_sameLocation(location, _savedLocation)) {
        try {
          _savedLocation = await _apiService.saveMyLocation(token: widget.token, location: location);
        } on ApiException catch (error) {
          problems.add('location (${error.message})');
        }
      }

      final add = _selectedInterests.difference(_savedInterests);
      final remove = _savedInterests.difference(_selectedInterests);
      try {
        for (final id in add) {
          await _apiService.addInterest(token: widget.token, interestId: id);
          _savedInterests.add(id);
        }
        for (final id in remove) {
          await _apiService.removeInterest(token: widget.token, interestId: id);
          _savedInterests.remove(id);
        }
      } on ApiException catch (error) {
        problems.add('interests (${error.message})');
      }

      _showMessage(problems.isEmpty
          ? 'Profile updated.'
          : 'Profile updated, but these could not be saved: ${problems.join(', ')}.');
      final reloaded = _loadProfile();
      setState(() {
        _profileFuture = reloaded;
      });
    } on ApiException catch (error) {
      _showMessage(error.statusCode == 500
          ? 'Your profile could not be saved. Check your details and try again.'
          : error.message);
    } finally {
      if (mounted) {
        setState(() => _saving = false);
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

  // Validation mirrors actions/update_profile.php.
  static String? _required(String? value, String label) =>
      (value ?? '').trim().isEmpty ? 'Enter your $label.' : null;

  static String? _validateUsername(String? value) {
    final text = (value ?? '').trim();
    if (text.isEmpty) {
      return 'Enter a username.';
    }
    if (!RegExp(r'^[A-Za-z0-9_]+$').hasMatch(text)) {
      return 'Use letters, numbers and underscores only.';
    }
    return null;
  }

  static String? _validateAge(String? value) {
    final age = int.tryParse((value ?? '').trim());
    if (age == null || age < 18 || age > 120) {
      return 'Age must be between 18 and 120.';
    }
    return null;
  }

  static String? _validateAvatarUrl(String? value) {
    final text = (value ?? '').trim();
    if (text.isEmpty) {
      return null;
    }
    final uri = Uri.tryParse(text);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      return 'Avatar must be a valid URL.';
    }
    return null;
  }

  static InputDecoration _decoration(String label, {String? helper}) => InputDecoration(
        labelText: label,
        helperText: helper,
        helperMaxLines: 2,
        border: const OutlineInputBorder(),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: shellMenuButton(context),
        title: const Text('Profile'),
        actions: shellNotificationActions(context),
      ),
      body: FutureBuilder<Profile?>(
        future: _profileFuture,
        builder: (BuildContext context, AsyncSnapshot<Profile?> snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(friendlyErrorMessage(snapshot.error)),
              ),
            );
          }

          final profile = snapshot.data;
          final catalog = _catalog;
          final location = _location;
          return Form(
            key: _formKey,
            child: ListView(
              // Bottom padding keeps Save clear of the Invite button.
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 80),
              children: <Widget>[
                Center(
                  child: _EditableAvatar(
                    preview: _newPhoto,
                    uploading: _uploadingPhoto,
                    onTap: _saving ? null : _choosePhoto,
                    current: ProfileAvatar(
                      imageUrl: profile == null
                          ? ''
                          : _apiService.resolveMediaUrl(profile.avatarUrl),
                      isOnline: profile?.isOnline ?? false,
                      isVerified: profile?.hasSubmittedVerification ?? false,
                      radius: 48,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Center(
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      TextButton.icon(
                        key: const Key('profile-change-photo'),
                        onPressed: _saving ? null : _choosePhoto,
                        icon: const Icon(Icons.photo_camera_outlined, size: 18),
                        label: Text(_newPhoto == null
                            ? 'Change photo'
                            : 'Choose another photo'),
                      ),
                      if (_newPhoto != null)
                        TextButton(
                          onPressed: _saving ? null : _discardPhoto,
                          child: const Text('Cancel'),
                        ),
                    ],
                  ),
                ),
                if (_newPhoto != null && _photoError == null)
                  Center(
                    child: Text(
                      _uploadingPhoto
                          ? 'Uploading photo...'
                          : 'Tap Save profile to use this photo.',
                      style: const TextStyle(color: Color(0xFF6B5961)),
                    ),
                  ),
                if (_photoError != null)
                  Center(
                    child: Text(
                      _photoError!,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  ),
                if (profile != null) ...<Widget>[
                  const SizedBox(height: 10),
                  Center(child: ProfileStatusBadges(profile: profile)),
                ],
                const SizedBox(height: 12),
                Center(
                  child: Text(
                    widget.user.email,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(height: 16),
                VerificationSection(
                  verification: _verification,
                  loading: _verificationLoading,
                  onVerify: _openVerification,
                ),
                const SizedBox(height: 12),
                ProfileTipsCard(
                  profile: profile,
                  verified: _verification?.isVerified ?? false,
                  keepPercent: (100 - (_sellerStatus?.commissionPercent ?? 10)).round(),
                  onOpenUploads: _openUploads,
                  onOpenRecentVideos: ShellScope.maybeOf(context)?.openRecentVideos,
                ),
                const SizedBox(height: 20),
                TextFormField(
                  key: const Key('profile-display-name'),
                  controller: _displayNameController,
                  maxLength: 120,
                  decoration: _decoration('Display name'),
                  validator: (String? v) => _required(v, 'display name'),
                ),
                const SizedBox(height: 4),
                TextFormField(
                  key: const Key('profile-username'),
                  controller: _usernameController,
                  maxLength: 40,
                  inputFormatters: <TextInputFormatter>[
                    FilteringTextInputFormatter.deny(RegExp(r'\s')),
                  ],
                  decoration: _decoration('Username'),
                  validator: _validateUsername,
                ),
                const SizedBox(height: 4),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    SizedBox(
                      width: 110,
                      child: TextFormField(
                        key: const Key('profile-age'),
                        controller: _ageController,
                        keyboardType: TextInputType.number,
                        inputFormatters: <TextInputFormatter>[
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(3),
                        ],
                        decoration: _decoration('Age'),
                        validator: _validateAge,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextFormField(
                        key: const Key('profile-city'),
                        controller: _cityController,
                        maxLength: 120,
                        decoration: _decoration('City'),
                        validator: (String? v) => _required(v, 'city'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                DropdownButtonFormField<String>(
                  key: const Key('profile-gender'),
                  initialValue: _gender,
                  decoration: _decoration('I am'),
                  items: <DropdownMenuItem<String>>[
                    for (final entry in kGenderOptions.entries)
                      DropdownMenuItem<String>(value: entry.key, child: Text(entry.value)),
                  ],
                  onChanged: _saving ? null : (String? v) => setState(() => _gender = v),
                  validator: (String? v) => v == null ? 'Choose your gender.' : null,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: const Key('profile-looking-for'),
                  initialValue: _lookingFor,
                  decoration: _decoration('I want to meet'),
                  items: <DropdownMenuItem<String>>[
                    for (final entry in kLookingForOptions.entries)
                      DropdownMenuItem<String>(value: entry.key, child: Text(entry.value)),
                  ],
                  onChanged: _saving
                      ? null
                      : (String? v) => setState(() => _lookingFor = v ?? 'everyone'),
                ),
                if (catalog != null) ...<Widget>[
                  const SizedBox(height: 12),
                  InputDecorator(
                    decoration: _decoration(
                      'My location',
                      helper: 'Used to show you posts shared with your state or LGA.',
                    ),
                    child: InkWell(
                      key: const Key('profile-location'),
                      onTap: _saving ? null : _chooseLocation,
                      child: Row(
                        children: <Widget>[
                          const Icon(Icons.place_outlined, size: 20, color: Color(0xFFE91E63)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(location == null ? 'Choose your state' : catalog.label(location)),
                          ),
                          const Icon(Icons.edit_outlined, size: 18),
                        ],
                      ),
                    ),
                  ),
                ],
                if (_showWalletBalance != null) ...<Widget>[
                  const SizedBox(height: 12),
                  Card(
                    child: SwitchListTile(
                      secondary: const Icon(Icons.account_balance_wallet_outlined),
                      activeThumbColor: const Color(0xFFE91E63),
                      title: const Text('Show my wallet balance on my profile'),
                      subtitle: const Text(
                        'Off by default. When off, only you can see your balance.',
                      ),
                      value: _showWalletBalance!,
                      onChanged: _savingWalletPrivacy ? null : _setWalletPrivacy,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: const Key('profile-visibility'),
                  initialValue: _visibility,
                  isExpanded: true,
                  decoration: _decoration('Who can view my personal page?'),
                  items: <DropdownMenuItem<String>>[
                    for (final entry in kVisibilityOptions.entries)
                      DropdownMenuItem<String>(value: entry.key, child: Text(entry.value)),
                  ],
                  onChanged: _saving
                      ? null
                      : (String? v) => setState(() => _visibility = v ?? 'public'),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('profile-avatar-url'),
                  controller: _avatarUrlController,
                  maxLength: 500,
                  keyboardType: TextInputType.url,
                  decoration: _decoration(
                    'Avatar URL',
                    helper: 'Optional. Choosing a photo above replaces this link.',
                  ),
                  validator: _validateAvatarUrl,
                ),
                const SizedBox(height: 4),
                TextFormField(
                  key: const Key('profile-bio'),
                  controller: _bioController,
                  minLines: 3,
                  maxLines: 5,
                  maxLength: 1000,
                  decoration: _decoration('About me'),
                  validator: (String? v) => (v ?? '').trim().isEmpty ? 'Tell people a little about you.' : null,
                ),
                if (_interests.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  Text('Interests', style: Theme.of(context).textTheme.titleSmall),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: <Widget>[
                      for (final interest in _interests)
                        FilterChip(
                          key: Key('interest-${_interestId(interest)}'),
                          label: Text('${interest['name']}'),
                          selected: _selectedInterests.contains(_interestId(interest)),
                          selectedColor: const Color(0xFFFCE4EC),
                          onSelected: _saving
                              ? null
                              : (bool on) => setState(() {
                                    final id = _interestId(interest);
                                    on ? _selectedInterests.add(id) : _selectedInterests.remove(id);
                                  }),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 18),
                SizedBox(
                  height: 50,
                  child: ElevatedButton.icon(
                    onPressed: _saving ? null : _save,
                    icon: _saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.save),
                    label: const Text('Save profile'),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Profile photo with a camera badge. Shows [preview] (a newly chosen photo)
/// in place of the current one, with a spinner while it uploads.
class _EditableAvatar extends StatelessWidget {
  const _EditableAvatar({
    required this.current,
    required this.preview,
    required this.uploading,
    required this.onTap,
  });

  final Widget current;
  final PickedPostImage? preview;
  final bool uploading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final photo = preview;
    return Semantics(
      button: true,
      label: 'Change profile photo',
      child: GestureDetector(
        onTap: onTap,
        child: SizedBox(
          width: 96,
          height: 96,
          child: Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              if (photo == null)
                current
              else
                CircleAvatar(
                  key: const Key('profile-photo-preview'),
                  radius: 48,
                  backgroundColor: const Color(0xFFF1E7EC),
                  backgroundImage: MemoryImage(photo.bytes),
                ),
              if (uploading)
                const Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Color(0x88000000),
                      shape: BoxShape.circle,
                    ),
                    child: Center(
                      child: CircularProgressIndicator(color: Colors.white),
                    ),
                  ),
                ),
              Positioned(
                right: -2,
                bottom: -2,
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE91E63),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 2),
                  ),
                  child: const Icon(
                    Icons.photo_camera,
                    size: 16,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
