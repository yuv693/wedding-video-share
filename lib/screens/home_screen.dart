import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/backend.dart';
import '../widgets/account_access_card.dart';
import '../services/video_upload_service.dart';
import '../services/persistent_video_picker.dart';
import 'wedding_studio_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final _uploadService = VideoUploadService();
  final _appLinks = AppLinks();
  final Razorpay _razorpay = Razorpay();
  StreamSubscription<Uri>? _linkSubscription;
  Timer? _statusRefreshTimer;
  bool _refreshing = false;
  bool _busy = false, _uploading = false, _autoDeleteConsent = false, _pauseRequested = false;
  String? _currentUploadName;
  String? _pendingRazorpayOrderId;
  int _selectedTab = 0;
  double _uploadProgress = 0;
  String? _status, _driveEmail, _shareUrl, _sharePin;
  Map<String, dynamic>? _order, _quota;
  List<Map<String, dynamic>> _videos = [];
  List<Map<String, dynamic>> _notifications = [];
  List<Map<String, dynamic>> _downloadActivity = [];
  bool? _shareLinkActive;
  List<PersistentVideo> _pendingUploads = [];

  int get _activeVideoCount => _videos.where((v) => v['upload_status'] != 'deleted' && v['deleted_at'] == null).length;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _razorpay.on(Razorpay.EVENT_PAYMENT_SUCCESS, _handlePaymentSuccess);
    _razorpay.on(Razorpay.EVENT_PAYMENT_ERROR, _handlePaymentError);
    _razorpay.on(Razorpay.EVENT_EXTERNAL_WALLET, _handleExternalWallet);
    _statusRefreshTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted && WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        unawaited(_refresh());
      }
    });
    _linkSubscription = _appLinks.uriLinkStream.listen(_handleIncomingLink);
    unawaited(_loadInitialLink());
    _refresh();
    _loadPendingUploads();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _statusRefreshTimer?.cancel();
    _linkSubscription?.cancel();
    _razorpay.clear();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  Future<void> _loadInitialLink() async {
    try {
      _handleIncomingLink(await _appLinks.getInitialLink());
    } catch (_) {}
  }

  void _handleIncomingLink(Uri? uri) {
    if (uri != null && uri.scheme == 'weddingvideoshare' && uri.host == 'drive-connected' && mounted) {
      setState(() => _status = 'Google Drive connection returned to the app. Refreshing account details…');
      _loadQuota();
    }
  }

  Map<String, dynamic> _map(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return value.map((k, v) => MapEntry(k.toString(), v));
    return <String, dynamic>{};
  }

  Future<void> _startNewWedding() async {
    if (_order?['upload_locked'] != true) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Start another wedding?'),
        content: const Text('This creates a separate customer account for a new wedding. The new account needs its own ₹299 payment. Your completed wedding remains saved in the previous account. Your saved Google Drive connection will be reused.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Create new account')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() { _busy = true; _status = null; });
    try {
      final sourceSession = supabase.auth.currentSession;
      if (sourceSession == null || sourceSession.accessToken.isEmpty) {
        throw Exception('Your customer session has expired. Please close and reopen the app, then try again.');
      }
      final prepared = await supabase.functions.invoke(
        'google-drive-oauth',
        body: {'action': 'transfer_prepare'},
        headers: {'Authorization': 'Bearer ${sourceSession.accessToken}'},
      );
      final preparedData = _map(prepared.data);
      final transferToken = preparedData['transferToken']?.toString();
      if (prepared.status != 200 ||
          preparedData['ok'] != true ||
          transferToken == null ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(transferToken)) {
        throw Exception(preparedData['error']?.toString() ??
            'Could not securely prepare your saved Google Drive connection.');
      }

      await supabase.auth.signOut();
      final signedIn = await supabase.auth.signInAnonymously();
      final targetCustomerId = signedIn.user?.id ?? supabase.auth.currentUser?.id;
      if (targetCustomerId == null) {
        throw Exception('A new customer account could not be created.');
      }

      final targetSession = supabase.auth.currentSession;
      if (targetSession == null || targetSession.accessToken.isEmpty) {
        throw Exception('The new customer session could not be authenticated. Please reopen the app and try again.');
      }
      final claimed = await supabase.functions.invoke(
        'google-drive-oauth',
        body: {
          'action': 'transfer_claim',
          'transferToken': transferToken,
        },
        headers: {'Authorization': 'Bearer ${targetSession.accessToken}'},
      );
      final claimedData = _map(claimed.data);
      if (claimed.status != 200 || claimedData['ok'] != true) {
        throw Exception(claimedData['error']?.toString() ??
            'The saved Google Drive connection could not be restored. Please reconnect Google Drive.');
      }

      if (!mounted) return;
      setState(() {
        _order = null;
        _videos = [];
        _notifications = [];
        _quota = null;
        _driveEmail = null;
        _shareUrl = null;
        _sharePin = null;
        _pendingRazorpayOrderId = null;
        _status = 'New wedding account created. Your saved Google Drive is connected.';
      });
      await _refresh();
      await _loadPendingUploads();
    } catch (e) {
      if (mounted) {
        setState(() => _status = 'Could not start a new wedding: $e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _logout() async {
    final user = supabase.auth.currentUser;
    final recoveryEmail = user?.emailConfirmedAt != null ? user?.email : null;
    final canRecover = recoveryEmail != null && recoveryEmail.isNotEmpty;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Log out?'),
        content: Text(
          canRecover
              ? 'You can sign in again using your verified recovery email ($recoveryEmail). Your wedding data remains saved in your account.'
              : 'Your recovery email is not verified. If you log out, you may not be able to access this anonymous customer account again on this device. Please verify a recovery email first if you need to keep access. Do you still want to log out?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            child: const Text('Log out'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await supabase.auth.signOut();
      if (mounted) {
        setState(() {
          _selectedTab = 0;
          _status = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _status = 'Could not log out. Please try again: $e');
      }
    }
  }

  Future<void> _refresh() async {
    if (_refreshing || !mounted) return;
    _refreshing = true;
    try {
      await _loadOrder();
      await _loadQuota();
      await _loadNotifications();
      await _loadDownloadActivity();
    } finally {
      _refreshing = false;
    }
  }

  Future<void> _loadOrder() async {
    try {
      final row = await supabase.from('wedding_orders')
        .select('id,payment_status,upload_locked,workflow_status')
        .maybeSingle();
      if (!mounted) return;
      setState(() => _order = row);
      if (row != null) {
        final videos = await supabase.from('wedding_videos')
          .select('id,original_filename,file_size_bytes,upload_status,google_drive_account_email,deleted_at,auto_delete_consent_at')
          .eq('order_id', row['id'])
          .order('created_at', ascending: true);
        if (mounted) setState(() {
          _videos = videos.map((v) => _map(v)).toList();
          final activeVideos = _videos.where((v) => v['upload_status'] == 'uploaded' && v['deleted_at'] == null).toList();
          _autoDeleteConsent = activeVideos.isNotEmpty && activeVideos.every((v) => v['auto_delete_consent_at'] != null);
        });
      } else {
        setState(() { _videos = []; _autoDeleteConsent = false; });
      }
    } catch (_) {
      if (mounted) setState(() => _status = 'Account status could not be loaded. Pull down to refresh.');
    }
  }

  Future<void> _loadQuota() async {
    try {
      final session = supabase.auth.currentSession;
      if (session == null || session.accessToken.isEmpty) {
        throw Exception('Customer session is not ready. Please reopen the app and try again.');
      }
      final response = await supabase.functions.invoke(
        'google-drive-storage',
        body: {'action': 'quota'},
        headers: {'Authorization': 'Bearer ${session.accessToken}'},
      );
      final data = _map(response.data);
      if (!mounted) return;
      if (response.status == 200 && data['ok'] == true) {
        setState(() {
          _quota = data;
          _driveEmail = data['email']?.toString();
          if (_status?.startsWith('Google Drive') == true) _status = null;
        });
      } else {
        final reason = data['error']?.toString() ?? 'DRIVE_CONNECTION_CHECK_FAILED';
        setState(() => _status = 'Google Drive check failed: $reason. Please reconnect Google Drive.');
      }
    } catch (e) {
      if (mounted) setState(() => _status = 'Google Drive check failed. Please reconnect Google Drive.');
    }
  }

  Future<void> _loadDownloadActivity() async {
    final orderId = _order?['id']?.toString();
    if (orderId == null || _order?['payment_status'] != 'paid') {
      if (mounted) setState(() { _downloadActivity = []; _shareLinkActive = null; });
      return;
    }
    try {
      final response = await supabase.functions.invoke('wedding-share', body: {
        'action': 'get_download_activity',
        'orderId': orderId,
      });
      final data = _map(response.data);
      if (response.status != 200 || data['ok'] != true) return;
      if (!mounted) return;
      setState(() {
        _shareLinkActive = data['shareActive'] == true;
        _downloadActivity = (data['downloads'] as List? ?? []).map((row) => _map(row)).toList();
      });
    } catch (_) {
      // Activity is informational; a temporary network error must not block sharing.
    }
  }

  Widget _downloadActivityPanel(Color burgundy) {
    final active = _downloadActivity.where((d) => d['status'] == 'downloading').toList();
    final completed = _downloadActivity.where((d) => d['status'] == 'completed').toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 24),
        const Text('Guest download activity', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text(
          _shareLinkActive == false
              ? 'Link blocked: all videos included in this share have completed transfer.'
              : 'Completed ${completed.length} recent transfer(s) · ${active.length} currently downloading',
          style: const TextStyle(color: Colors.black54, fontSize: 12),
        ),
        if (_downloadActivity.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 10),
            child: Text('No guest downloads yet. Activity will appear here when a guest starts downloading.'),
          )
        else
          ..._downloadActivity.map((d) {
            final expected = (d['bytesExpected'] as num?)?.toDouble() ?? 0;
            final transferred = (d['bytesTransferred'] as num?)?.toDouble() ?? 0;
            final progress = expected <= 0 ? 0.0 : (transferred / expected).clamp(0.0, 1.0);
            final status = d['status']?.toString() ?? 'unknown';
            final label = status == 'completed' ? 'Completed' : status == 'downloading' ? 'Downloading' : status == 'interrupted' ? 'Interrupted' : status;
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(d['filename']?.toString() ?? 'Wedding video', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))),
                  Text(label, style: TextStyle(fontSize: 12, color: status == 'completed' ? Colors.green.shade700 : burgundy)),
                ]),
                const SizedBox(height: 5),
                LinearProgressIndicator(value: status == 'completed' ? 1 : progress),
                const SizedBox(height: 3),
                Text('${(progress * 100).toStringAsFixed(0)}% · ${(transferred / (1024 * 1024)).toStringAsFixed(1)} / ${(expected / (1024 * 1024)).toStringAsFixed(1)} MB', style: const TextStyle(fontSize: 11, color: Colors.black54)),
              ]),
            );
          }),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: _loadDownloadActivity,
            icon: const Icon(Icons.refresh, size: 16),
            label: const Text('Refresh activity'),
          ),
        ),
      ],
    );
  }

  Future<void> _loadNotifications() async {
    try {
      final rows = await supabase.from('customer_notifications')
        .select('id,notification_type,title,message,created_at,read_at')
        .order('created_at', ascending: false)
        .limit(5);
      if (!mounted) return;
      setState(() => _notifications = rows.map((row) => _map(row)).toList());
    } catch (_) {
      // Notifications are optional UI; the server remains the source of truth.
    }
  }

  Future<void> _connectDrive() async {
    setState(() { _busy = true; _status = null; });
    try {
      final session = supabase.auth.currentSession;
      if (session == null || session.accessToken.isEmpty) {
        throw Exception('Customer session is not ready. Please reopen the app and try again.');
      }
      final response = await supabase.functions.invoke(
        'google-drive-oauth',
        body: {'action': 'start'},
        headers: {'Authorization': 'Bearer ${session.accessToken}'},
      );
      final data = _map(response.data);
      final authUrl = data['authorizationUrl']?.toString();
      if (response.status != 200 || authUrl == null) {
        throw Exception(data['error']?.toString() ?? 'Google Drive setup is not ready.');
      }
      if (!await launchUrl(Uri.parse(authUrl), mode: LaunchMode.externalApplication)) {
        throw Exception('Could not open Google sign-in.');
      }
      if (mounted) setState(() => _status = 'Finish Google permission in the browser, then return to this app.');
    } catch (e) {
      if (mounted) setState(() => _status = 'Drive connection: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startPayment() async {
    if (!_videos.any((v) => v['upload_status'] == 'uploaded' && v['deleted_at'] == null) || _order == null) {
      setState(() => _status = 'Upload your wedding video first. Payment is needed when you share it.');
      return;
    }
    if (_order?['payment_status'] == 'paid') {
      setState(() => _status = 'Your ₹299 payment is already verified. Create your private share link.');
      return;
    }
    setState(() { _busy = true; _status = null; });
    try {
      final response = await supabase.functions.invoke('razorpay-payments', body: {'action': 'create_order'});
      final data = _map(response.data);
      final keyId = data['keyId']?.toString();
      final gatewayOrderId = data['razorpayOrderId']?.toString();
      final amountPaise = (data['amountPaise'] as num?)?.toInt();
      if (response.status != 200 || data['ok'] != true || keyId == null || gatewayOrderId == null || amountPaise != 29900) {
        throw Exception(data['error']?.toString() ?? 'Razorpay checkout could not be started.');
      }
      _pendingRazorpayOrderId = gatewayOrderId;
      _razorpay.open({
        'key': keyId, 'amount': amountPaise, 'currency': 'INR',
        'name': 'Wedding Video Share',
        'description': 'One wedding video upload and private sharing',
        'order_id': gatewayOrderId,
        'retry': {'enabled': true, 'max_count': 2},
        'theme': {'color': '#6F2438'},
      });
    } catch (e) {
      if (mounted) setState(() => _status = 'Payment setup: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handlePaymentSuccess(PaymentSuccessResponse payment) async {
    final gatewayOrderId = payment.orderId ?? _pendingRazorpayOrderId;
    final paymentId = payment.paymentId;
    final signature = payment.signature;
    if (gatewayOrderId == null || paymentId == null || signature == null) {
      if (mounted) setState(() => _status = 'Payment received by checkout, but verification details are missing. Refresh before trying again.');
      return;
    }
    if (!mounted) return;
    setState(() { _busy = true; _status = 'Payment received. Verifying securely with Razorpay…'; });
    try {
      final response = await supabase.functions.invoke('razorpay-payments', body: {
        'action': 'verify_payment',
        'razorpayOrderId': gatewayOrderId,
        'razorpayPaymentId': paymentId,
        'razorpaySignature': signature,
      });
      final data = _map(response.data);
      if (response.status != 200 || data['ok'] != true || data['verified'] != true) {
        throw Exception(data['error']?.toString() ?? 'Server could not verify this payment yet.');
      }
      _pendingRazorpayOrderId = null;
      await _refresh();
      if (mounted) setState(() => _status = _order?['payment_status'] == 'paid'
        ? '₹299 payment verified. Your private sharing is unlocked.'
        : '₹299 payment verified. Refreshing your wedding account…');
    } catch (e) {
      if (mounted) setState(() => _status = 'Payment verification pending: $e. Do not pay again; refresh this screen.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _handlePaymentError(PaymentFailureResponse error) {
    _pendingRazorpayOrderId = null;
    if (mounted) setState(() => _status = 'Payment was not completed: ${error.message ?? 'Please try again.'}');
  }

  void _handleExternalWallet(ExternalWalletResponse wallet) {
    if (mounted) setState(() => _status = 'External wallet selected: ${wallet.walletName ?? 'wallet'}. Complete payment in the wallet.');
  }

  Future<void> _loadPendingUploads() async {
    try {
      final items = await PersistentVideo.pending();
      if (mounted) setState(() => _pendingUploads = items);
    } catch (_) {
      // Persistent picker is available on supported Android builds.
    }
  }

  Future<void> _chooseAndUpload() async {
    if (_order?['upload_locked'] == true || _activeVideoCount >= 10) {
      setState(() => _status = 'This wedding has reached its 10-video limit. Create a new account for another wedding.');
      return;
    }
    setState(() { _busy = true; _status = null; _uploadProgress = 0; });
    try {
      if (_order == null) {
        final prepared = await supabase.functions.invoke('razorpay-payments', body: {'action': 'prepare_upload'});
        final preparedData = _map(prepared.data);
        if (prepared.status != 200 || preparedData['ok'] != true) {
          throw Exception(preparedData['note']?.toString() ?? preparedData['error']?.toString() ?? 'Could not prepare your upload.');
        }
        await _loadOrder();
      }
      if (_order == null) throw Exception('Your wedding upload could not be prepared. Please refresh and try again.');
      final picked = await PersistentVideo.pick(_order!['id'].toString());
      if (picked.isEmpty) return;
      if (_activeVideoCount + picked.where((p) => !_videos.any((v) =>
          v['original_filename'] == p.name &&
          (v['file_size_bytes'] as num?)?.toInt() == p.size &&
          v['upload_status'] == 'uploaded')).length > 10) {
        throw Exception('You can upload up to 10 videos in one wedding. Select fewer new videos.');
      }
      await _loadPendingUploads();
      await _uploadPendingVideos(picked);
    } catch (e) {
      if (mounted) setState(() => _status = 'Upload: $e');
    } finally {
      if (mounted) setState(() { _busy = false; _uploading = false; });
    }
  }

  Future<void> _resumePendingUploads() async {
    if (_order == null) {
      await _loadOrder();
    }
    final orderId = _order?['id']?.toString();
    if (orderId == null) {
      setState(() => _status = 'Please refresh your wedding account before resuming.');
      return;
    }
    final items = _pendingUploads.where((item) => item.orderId == orderId).toList();
    if (items.isEmpty) {
      setState(() => _status = 'No saved uploads for this wedding account.');
      return;
    }
    setState(() { _busy = true; _status = null; });
    try {
      await _uploadPendingVideos(items);
    } catch (e) {
      if (mounted) setState(() => _status = 'Resume upload: $e');
    } finally {
      if (mounted) setState(() { _busy = false; _uploading = false; });
    }
  }

  Future<void> _uploadPendingVideos(List<PersistentVideo> items) async {
    if (_order == null) throw Exception('Wedding account is not ready.');
    final pending = items.where((item) => !_videos.any((v) =>
      v['original_filename'] == item.name &&
      (v['file_size_bytes'] as num?)?.toInt() == item.size &&
      v['upload_status'] == 'uploaded')).toList();
    if (pending.isEmpty) {
      setState(() => _status = 'These videos are already uploaded.');
      return;
    }
    setState(() { _uploading = true; _busy = false; _pauseRequested = false; });
    var completed = 0;
    for (final item in pending) {
      if (!mounted) return;
      setState(() {
        _currentUploadName = item.name;
        _status = 'Uploading video ${completed + 1} of ${pending.length}: ${item.name}';
        _uploadProgress = completed / pending.length;
      });
      try {
        await _uploadService.upload(
          orderId: _order!['id'].toString(),
          file: item.toPlatformFile(),
          streamFromOffset: item.streamFrom,
          shouldPause: () => _pauseRequested,
          onProgress: (value) {
            if (mounted) setState(() => _uploadProgress = (completed + value) / pending.length);
          },
        );
      } on UploadPausedException {
        if (mounted) setState(() {
          _status = 'Upload paused safely. Tap Resume Upload to continue from the saved Google Drive checkpoint.';
          _uploading = false;
          _currentUploadName = null;
        });
        return;
      }
      await PersistentVideo.remove(item.uri);
      completed++;
      if (mounted) {
        setState(() {
          _pendingUploads.removeWhere((p) => p.uri == item.uri);
          _uploadProgress = completed / pending.length;
        });
      }
      await _loadOrder();
    }
    if (!mounted) return;
    setState(() {
      _shareUrl = null;
      _sharePin = null;
      _status = '${completed} video(s) uploaded successfully. You can share all videos using one private link.';
      _uploading = false;
      _currentUploadName = null;
      _uploadProgress = 1;
    });
    await _loadOrder();
  }

  Future<void> _updateAutoDeleteConsent(bool consent) async {
    final targets = _videos.where((v) => v['upload_status'] == 'uploaded' && v['deleted_at'] == null).toList();
    if (targets.isEmpty) return;
    final previous = _autoDeleteConsent;
    setState(() { _autoDeleteConsent = consent; _status = null; });
    try {
      for (final video in targets) {
        final response = await supabase.functions.invoke('google-drive-storage', body: {
          'action': 'set_auto_delete_consent',
          'videoId': video['id'],
          'consent': consent,
        });
        final data = _map(response.data);
        if (response.status != 200 || data['ok'] != true) {
          throw Exception(data['error']?.toString() ?? 'Could not update automatic deletion consent.');
        }
      }
      if (mounted) setState(() => _status = consent
        ? 'Automatic Google Drive deletion is enabled for all videos after each receiver download is verified.'
        : 'Automatic Google Drive deletion consent has been withdrawn. Your Drive copies will be kept.');
    } catch (e) {
      if (mounted) setState(() { _autoDeleteConsent = previous; _status = 'Consent update: $e'; });
    }
  }

  Future<void> _makeShareLink() async {
    if (_order == null || !_videos.any((v) => v['upload_status'] == 'uploaded' && v['deleted_at'] == null)) return;
    if (_order?['payment_status'] != 'paid') {
      await _startPayment();
      return;
    }
    setState(() { _busy = true; _status = null; });
    try {
      final response = await supabase.functions.invoke('wedding-share', body: {
        'action': 'create_share',
        'orderId': _order!['id'],
      });
      final data = _map(response.data);
      final url = data['shareUrl']?.toString();
      if (response.status != 200 || data['ok'] != true || url == null) {
        throw Exception(data['error']?.toString() ?? 'Could not create the private link.');
      }
      if (mounted) setState(() { _shareUrl = url; _sharePin = data['downloadPin']?.toString(); _status = 'Private link and 6-digit download password are ready. Send them separately.'; });
    } catch (e) {
      final message = e.toString().toLowerCase();
      if (mounted) setState(() => _status = message.contains('timed out') || message.contains('socketexception')
        ? 'Internet connection timed out while creating the link. Check your internet and tap Create / refresh private link to retry.'
        : 'Share link could not be created: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createAndShareGuestLink() async {
    if (_shareUrl == null) {
      await _makeShareLink();
    }
    if (!mounted || _shareUrl == null) return;
    await _shareGuestLink();
  }

  Future<void> _deleteSingleDriveVideo(Map<String, dynamic> video) async {
    final name = video['original_filename']?.toString() ?? 'this video';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete this uploaded video?'),
        content: Text('Delete "$name" from your Google Drive? This cannot be undone. The original video on your phone will remain safe. You can then upload the correct video.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF6F2438)),
            child: const Text('Delete this video'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() { _busy = true; _status = null; });
    try {
      final response = await supabase.functions.invoke('google-drive-storage', body: {
        'action': 'delete_video',
        'videoId': video['id'],
      });
      final data = _map(response.data);
      if (response.status != 200 || data['ok'] != true || data['deleted'] != true) {
        throw Exception(data['error']?.toString() ?? 'Could not delete this Google Drive video.');
      }
      if (mounted) setState(() {
        _shareUrl = null;
        _sharePin = null;
        _status = '"$name" deleted from Google Drive. Your phone original is safe. You can upload the correct video now.';
      });
      await _loadOrder();
    } catch (e) {
      if (mounted) setState(() => _status = 'Delete video: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteDriveCopy() async {
    final targets = _videos.where((v) => v['upload_status'] == 'uploaded' && v['deleted_at'] == null).toList();
    if (targets.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete your Google Drive copies?'),
        content: Text(
          'This permanently deletes ${targets.length} Wedding Video Share copy/copies from your Google Drive. '
          'The original videos on your phone will not be touched.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Keep videos')),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF6F2438)),
            child: const Text('Delete Drive copies'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() { _busy = true; _status = null; });
    try {
      for (final video in targets) {
        final response = await supabase.functions.invoke('google-drive-storage', body: {
          'action': 'delete_video',
          'videoId': video['id'],
        });
        final data = _map(response.data);
        if (response.status != 200 || data['ok'] != true || data['deleted'] != true) {
          throw Exception(data['error']?.toString() ?? 'A Google Drive copy could not be deleted.');
        }
      }
      if (mounted) setState(() => _status =
          'All selected Google Drive copies were deleted. Your phone originals remain untouched.');
      await _loadOrder();
    } catch (e) {
      if (mounted) setState(() => _status = 'Delete: $e');
      await _loadOrder();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _notificationDate(dynamic value) {
    final parsed = DateTime.tryParse(value?.toString() ?? '');
    if (parsed == null) return '';
    final local = parsed.toLocal();
    return '${local.day.toString().padLeft(2, '0')}/${local.month.toString().padLeft(2, '0')}/${local.year}';
  }

  Future<void> _openLegal(String document) async {
    final uri = Uri.parse('https://github.com/yuv693/wedding-video-share/blob/main/docs/$document');
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _copyShareLink() async {
    if (_shareUrl == null) return;
    await Clipboard.setData(ClipboardData(text: _shareUrl!));
    if (mounted) setState(() => _status = 'Private link copied. Send the password separately.');
  }

  Future<void> _shareGuestLink() async {
    if (_shareUrl == null) return;
    await Share.share(
      'Here is your private wedding video link:\n${_shareUrl!}\n\nPlease ask me for the 6-digit download password separately.',
      subject: 'Wedding video link',
    );
  }

  Future<void> _shareDownloadPin() async {
    if (_sharePin == null) return;
    await Share.share(
      'Wedding video download password: ${_sharePin!}',
      subject: 'Wedding video password',
    );
  }

  String _bytes(dynamic value) {
    final n = value is num ? value.toDouble() : double.tryParse('$value') ?? 0;
    if (n >= 1024 * 1024 * 1024) return '${(n / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    if (n >= 1024 * 1024) return '${(n / (1024 * 1024)).toStringAsFixed(1)} MB';
    return '${(n / 1024).toStringAsFixed(0)} KB';
  }

  @override
  Widget build(BuildContext context) {
    const burgundy = Color(0xFF6F2438);
    final user = supabase.auth.currentUser;
    final paid = _order?['payment_status'] == 'paid';
    final locked = _order?['upload_locked'] == true;
    final videoReady = _videos.any((v) => v['upload_status'] == 'uploaded' && v['deleted_at'] == null);
    final videoDeleted = _videos.isNotEmpty && _videos.every((v) => v['upload_status'] == 'deleted');
    return Scaffold(
      appBar: AppBar(
        title: const Text('Wedding Video Share', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          IconButton(onPressed: _busy || _uploading ? null : _refresh, icon: const Icon(Icons.refresh), tooltip: 'Refresh'),
          IconButton(onPressed: _busy || _uploading ? null : () => setState(() => _selectedTab = 2), icon: const Icon(Icons.person_outline_rounded), tooltip: 'Account'),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        backgroundColor: Colors.white,
        indicatorColor: const Color(0xFFF4EAE6),
        selectedIndex: _selectedTab,
        onDestinationSelected: (index) => setState(() => _selectedTab = index),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home_rounded), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.video_library_outlined), selectedIcon: Icon(Icons.video_library_rounded), label: 'Videos'),
          NavigationDestination(icon: Icon(Icons.person_outline_rounded), selectedIcon: Icon(Icons.person_rounded), label: 'Account'),
          NavigationDestination(icon: Icon(Icons.movie_creation_outlined), selectedIcon: Icon(Icons.movie_creation), label: 'Studio'),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              if (_selectedTab == 0) ...[
              Container(
                padding: const EdgeInsets.all(22),
                decoration: BoxDecoration(color: const Color(0xFFF4EAE6), borderRadius: BorderRadius.circular(22)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Icon(Icons.favorite, color: burgundy, size: 34),
                  const SizedBox(height: 12),
                  const Text('Celebrate. Share. Cherish.',
                    style: TextStyle(fontSize: 13, letterSpacing: 1.2, fontWeight: FontWeight.w800, color: burgundy)),
                  const SizedBox(height: 8),
                  const Text('One wedding. One clear plan.',
                    style: TextStyle(fontSize: 23, height: 1.2, fontWeight: FontWeight.w800, color: burgundy)),
                  const SizedBox(height: 8),
                  Text(user?.email ?? user?.phone ?? 'Your account'),
                  const SizedBox(height: 8),
                  const Text('Your own Google Drive. Your memories stay in your control.',
                    style: TextStyle(color: Color(0xFF66575B), fontSize: 13)),
                ]),
              ),
              const SizedBox(height: 18),
              Card(color: Colors.white, elevation: 0, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: const BorderSide(color: Color(0xFFEADFD9))), child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Your Wedding', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  const Text('₹299  •  One-Wedding Plan'),
                  const Text('Upload up to 10 wedding videos, each up to 40 GB.'),
                  const Text('Maximum video size: 40 GB (decimal).'),
                  const SizedBox(height: 12),
                  if (paid)
                    const Row(children: [Icon(Icons.verified, color: Colors.green), SizedBox(width: 8), Text('Payment verified by server')])
                  else
                    const Text('Upload your wedding video first. Pay ₹299 only when you are ready to share it.\nRecovery email is optional.'),
                  if (_order != null) ...[
                    const SizedBox(height: 8),
                    Text('Order status: ${_order!['payment_status'] ?? 'pending'}'),
                    if (locked) const Text('This account has completed its video cycle.'),
                  ],
                ]),
              )),
              ],
              if (_selectedTab == 1) ...[
              Card(color: Colors.white, elevation: 0, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: const BorderSide(color: Color(0xFFEADFD9))), child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Your Drive. Your storage.', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Text(_driveEmail == null
                      ? 'Connect your Google Drive to store your wedding video securely using your own Drive storage.'
                      : 'Connected to your Google Drive: $_driveEmail'),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _busy || _uploading ? null : _connectDrive,
                    icon: const Icon(Icons.add_link),
                    label: Text(_driveEmail == null ? 'Connect Google Drive' : 'Reconnect Google Drive'),
                  ),
                  if (_quota != null) ...[
                    const SizedBox(height: 8),
                    Text('Drive used: ${_bytes(_quota!['usedBytes'])}  •  Available: ${_quota!['availableBytes'] == null ? 'Not reported' : _bytes(_quota!['availableBytes'])}'),
                  ],
                ]),
              )),
              const SizedBox(height: 12),
              Card(color: Colors.white, elevation: 0, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: const BorderSide(color: Color(0xFFEADFD9))), child: Padding(
                padding: const EdgeInsets.all(18),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Upload without the guesswork.', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  const Text('Choose up to 10 videos together. They upload one by one to your own Google Drive; phone originals are never deleted. If the app closes or the internet stops, reopen this app and tap Resume Upload.'),
                  const SizedBox(height: 12),
                  if (videoReady)
                    ..._videos.where((v) => v['upload_status'] == 'uploaded' && v['deleted_at'] == null).map((v) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(children: [
                        const Icon(Icons.check_circle, color: Colors.green, size: 18),
                        const SizedBox(width: 8),
                        Expanded(child: Text('${v['original_filename']} (${_bytes(v['file_size_bytes'])})')),
                        IconButton(
                          tooltip: 'Delete this uploaded video',
                          onPressed: _busy || _uploading ? null : () => _deleteSingleDriveVideo(v),
                          icon: const Icon(Icons.delete_outline, color: Color(0xFF6F2438)),
                        ),
                      ]),
                    )).toList(),
                  if (videoDeleted)
                    const Text('Some or all Google Drive copies were deleted. The phone originals remain untouched.'),
                  if (_pendingUploads.any((p) => p.orderId == (_order?['id']?.toString() ?? '')))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: _busy || _uploading || _driveEmail == null ? null : _resumePendingUploads,
                          icon: const Icon(Icons.play_circle_outline),
                          label: Text('Resume Upload (${_pendingUploads.where((p) => p.orderId == (_order?['id']?.toString() ?? '')).length} saved)'),
                        ),
                      ),
                    ),
                  if (!locked && _activeVideoCount < 10)
                    FilledButton.icon(
                      onPressed: _busy || _uploading || _driveEmail == null ? null : _chooseAndUpload,
                      style: FilledButton.styleFrom(backgroundColor: burgundy),
                      icon: const Icon(Icons.video_file),
                      label: Text(_videos.isEmpty ? 'Choose up to 10 wedding videos' : 'Add more videos (${10 - _activeVideoCount} slots left)'),
                    )
                  else
                    const Text('This wedding has reached its 10-video limit or is locked.'),
                  if (_uploading) ...[
                    const SizedBox(height: 14),
                    Row(children: [
                      const Expanded(child: Text('Uploading to your Google Drive…', style: TextStyle(fontWeight: FontWeight.w700))),
                      TextButton.icon(
                        onPressed: () => setState(() => _pauseRequested = true),
                        icon: const Icon(Icons.pause_circle_outline),
                        label: const Text('Pause'),
                      ),
                    ]),
                    if (_currentUploadName != null) Text(_currentUploadName!, maxLines: 1, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(value: _uploadProgress),
                    const SizedBox(height: 6),
                    Text('${(_uploadProgress * 100).toStringAsFixed(1)}% uploaded · resumable 8 MB chunks'),
                  ],
                  if (!paid) const Text('Payment is needed only when you share your uploaded video.', style: TextStyle(color: Colors.black54)),
                  if (_driveEmail == null) const Text('Connect Google Drive before uploading.', style: TextStyle(color: Colors.black54)),
                  if (locked) const Text('This account cannot upload more videos.', style: TextStyle(color: Colors.black54)),
                ]),
              )),
              if (videoReady) ...[
                const SizedBox(height: 12),
                Card(color: Colors.white, elevation: 0, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: const BorderSide(color: Color(0xFFEADFD9))), child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('A private link, ready to send.', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    const Text('Pay ₹299 to unlock private sharing. The link will automatically block only after every video included in it has completed transfer. Your original Google Drive videos will remain untouched.'),
                    const SizedBox(height: 12),
                    if (!paid)
                      FilledButton.icon(
                        onPressed: _busy || _uploading ? null : _startPayment,
                        icon: const Icon(Icons.lock_outline_rounded),
                        label: const Text('Pay ₹299 securely with Razorpay'),
                        style: FilledButton.styleFrom(backgroundColor: burgundy),
                      )
                    else
                      OutlinedButton.icon(
                        onPressed: _busy || _uploading ? null : _makeShareLink,
                        icon: const Icon(Icons.link),
                        label: const Text('Create / refresh private link'),
                      ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _busy || _uploading ? null : _createAndShareGuestLink,
                        icon: const Icon(Icons.share_rounded),
                        label: const Text('Share link on WhatsApp / other apps'),
                        style: FilledButton.styleFrom(backgroundColor: burgundy),
                      ),
                    ),
                    const Text(
                      'If a link has not been created in this app session, this button will create a fresh private link first, then open the Android share menu.',
                      style: TextStyle(color: Colors.black54, fontSize: 12),
                    ),
                    if (_shareUrl != null) ...[
                      const SizedBox(height: 8),
                      const Text('Private receiver link', style: TextStyle(fontWeight: FontWeight.w700)),
                      SelectableText(_shareUrl!, style: const TextStyle(fontSize: 12)),
                      const SizedBox(height: 12),
                      if (_sharePin != null) ...[
                        const Text('6-digit download password', style: TextStyle(fontWeight: FontWeight.w700)),
                        SelectableText(_sharePin!, style: const TextStyle(fontSize: 26, letterSpacing: 5, fontWeight: FontWeight.w800, color: burgundy)),
                        const Text('Send this password separately from the link.', style: TextStyle(color: Colors.black54, fontSize: 12)),
                        const SizedBox(height: 8),
                        OutlinedButton.icon(onPressed: () async { await Clipboard.setData(ClipboardData(text: _sharePin!)); if (mounted) setState(() => _status = 'Download password copied.'); }, icon: const Icon(Icons.password), label: const Text('Copy password')),
                      ],
                      const SizedBox(height: 8),
                      FilledButton.icon(
                        onPressed: _shareGuestLink,
                        icon: const Icon(Icons.chat_rounded),
                        label: const Text('Share on WhatsApp / other apps'),
                        style: FilledButton.styleFrom(backgroundColor: burgundy),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Choose WhatsApp, Gmail, Messages or any sharing app from the Android share menu. Send the 6-digit password separately.',
                        style: TextStyle(color: Colors.black54, fontSize: 12),
                      ),
                      const SizedBox(height: 8),
                      if (_sharePin != null)
                        OutlinedButton.icon(
                          onPressed: _shareDownloadPin,
                          icon: const Icon(Icons.password_rounded),
                          label: const Text('Share password separately'),
                        ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: _copyShareLink,
                        icon: const Icon(Icons.copy),
                        label: const Text('Copy guest link'),
                      ),
                    ],
                    const SizedBox(height: 14),
                    _downloadActivityPanel(burgundy),
                    const SizedBox(height: 14),
                    OutlinedButton.icon(
                      onPressed: _busy || _uploading ? null : _deleteDriveCopy,
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('Delete my Google Drive copy'),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Only the Drive copy is deleted. Your phone original is not touched.',
                      style: TextStyle(color: Colors.black54, fontSize: 12),
                    ),
                  ]),
                )),
              ],
              if (videoDeleted) ...[
                const SizedBox(height: 12),
                Card(
                  color: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: const BorderSide(color: Color(0xFFEADFD9))),
                  child: ListTile(
                    leading: const Icon(Icons.delete_sweep_outlined, color: burgundy),
                    title: const Text('Drive copy deleted'),
                    subtitle: const Text('Your phone original remains untouched. This account’s one-video plan stays used.'),
                  ),
                ),
              ],
              ],
              if (_selectedTab == 3) ...[
                const WeddingStudioHub(),
              ],
              if (_selectedTab == 2) ...[
              const SizedBox(height: 12),
              AccountAccessCard(onLinked: _refresh),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: _busy || _uploading ? null : _logout,
                  icon: const Icon(Icons.logout_rounded),
                  label: const Text('Log out'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.red.shade700,
                    side: BorderSide(color: Colors.red.shade300),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
              if (_order?['upload_locked'] == true) ...[
                const SizedBox(height: 12),
                Card(
                  color: const Color(0xFFF4EAE6),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                    side: const BorderSide(color: Color(0xFFE8D8D0)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.check_circle_rounded, color: Color(0xFF26734D), size: 34),
                        const SizedBox(height: 10),
                        const Text('Download complete!', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: burgundy)),
                        const SizedBox(height: 6),
                        const Text('Thank you for sharing your special day. The server verified the full video transfer. Your Google Drive copy is automatically deleted when you gave consent; your phone original remains untouched.'),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: () => setState(() => _selectedTab = 1),
                          icon: const Icon(Icons.video_library_outlined),
                          label: const Text('View video and storage'),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  color: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                    side: const BorderSide(color: Color(0xFFEADFD9)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Ready for another celebration?', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        const Text('Create a separate account for the next wedding. Your completed wedding stays saved in this account.'),
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: _busy ? null : _startNewWedding,
                            icon: const Icon(Icons.add_rounded),
                            label: const Text('Start another wedding'),
                            style: FilledButton.styleFrom(backgroundColor: burgundy),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Card(
                color: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: const BorderSide(color: Color(0xFFEADFD9))),
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.notifications_active_outlined, color: burgundy),
                          SizedBox(width: 8),
                          Text('Guest download updates', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (_notifications.isEmpty)
                        const Text('When your guest finishes the full video transfer, a completion update will appear here.')
                      else
                        for (final notification in _notifications)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(
                              notification['notification_type'] == 'receiver_download_completed'
                                  ? Icons.check_circle_rounded
                                  : notification['notification_type'] == 'share_ready'
                                      ? Icons.link_rounded
                                      : Icons.notifications_none_rounded,
                              color: notification['notification_type'] == 'receiver_download_completed'
                                  ? Colors.green
                                  : burgundy,
                            ),
                            title: Text(notification['title']?.toString() ?? 'Account update',
                                style: const TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: SelectableText(notification['message']?.toString() ?? ''),
                            trailing: Text(
                              _notificationDate(notification['created_at']),
                              style: const TextStyle(fontSize: 10, color: Colors.black54),
                            ),
                          ),
                    ],
                  ),
                ),
              ),
              if (_status != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: const Color(0xFFF8F0E8), borderRadius: BorderRadius.circular(12)),
                  child: Text(_status!),
                ),
              ],
              const SizedBox(height: 20),
              const Text('Wedding Video Share', textAlign: TextAlign.center,
                style: TextStyle(color: Colors.black54, fontSize: 12)),
              Wrap(
                alignment: WrapAlignment.center,
                children: [
                  TextButton(onPressed: () => _openLegal('privacy-policy.md'), child: const Text('Privacy Policy')),
                  TextButton(onPressed: () => _openLegal('terms-of-service.md'), child: const Text('Terms of Service')),
                ],
              ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
