import 'package:flutter/material.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// Owner console sections: payment history, revenue, customers, videos and profile.
class AdminSectionPage extends StatefulWidget {
  const AdminSectionPage({super.key, required this.section});
  final String section;

  @override
  State<AdminSectionPage> createState() => _AdminSectionPageState();
}

class _AdminSectionPageState extends State<AdminSectionPage> {
  bool loading = false;
  String error = '';
  String search = '';
  Map<String, dynamic> stats = {};
  List<dynamic> rows = [];
  final searchController = TextEditingController();

  String get action => switch (widget.section) {
    'history' => 'payments',
    'customers' => 'customers',
    'videos' => 'videos',
    _ => 'dashboard',
  };

  @override
  void initState() {
    super.initState();
    if (widget.section != 'profile') load();
  }

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }

  Future<void> load({String? query}) async {
    if (widget.section == 'profile' || loading) return;
    setState(() { loading = true; error = ''; });
    try {
      final endpoint = (widget.section == 'dashboard' || widget.section == 'history')
          ? 'wedding-studio-admin'
          : 'manual-payment-admin';
      final response = await Supabase.instance.client.functions.invoke(
        endpoint,
        body: {'action': action, if (query != null) 'search': query},
      );
      final data = response.data as Map;
      if (response.status != 200 || data['error'] != null) {
        throw Exception(data['error'] ?? 'Unable to load data');
      }
      if (!mounted) return;
      setState(() {
        if (widget.section == 'dashboard') {
          final billing = Map<String, dynamic>.from(data['billing'] as Map? ?? {});
          final usage = Map<String, dynamic>.from(data['usage'] as Map? ?? {});
          stats = {
            'totalRevenuePaise': billing['razorpayRevenuePaise'] ?? 0,
            'verifiedPayments': billing['razorpayVerifiedPayments'] ?? 0,
            'pendingPayments': billing['pendingPayments'] ?? 0,
            'pendingAmountPaise': 0,
            'totalOrders': billing['orders'] ?? 0,
            'totalVideos': usage['uploadedVideos'] ?? 0,
            'activeShares': usage['activePrivateShareLinks'] ?? 0,
          };
        } else {
          final key = widget.section == 'history' ? 'payments' : widget.section;
          rows = List<dynamic>.from(data[key] as List? ?? []);
          if (widget.section == 'history') {
            rows = rows.where((item) => item is Map && item['gateway'] == 'razorpay').toList();
          }
        }
      });
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  String money(dynamic paise) {
    final value = ((paise as num?)?.toDouble() ?? 0) / 100;
    return '₹${value.toStringAsFixed(2)}';
  }

  String date(dynamic value) {
    if (value == null) return '—';
    final parsed = DateTime.tryParse(value.toString())?.toLocal();
    if (parsed == null) return value.toString();
    return '${parsed.day.toString().padLeft(2, '0')}/${parsed.month.toString().padLeft(2, '0')}/${parsed.year} ${parsed.hour.toString().padLeft(2, '0')}:${parsed.minute.toString().padLeft(2, '0')}';
  }

  Widget metric(String label, String value, IconData icon) => Card(
    child: ListTile(
      leading: CircleAvatar(child: Icon(icon)),
      title: Text(value, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
      subtitle: Text(label),
    ),
  );

  Widget searchBar(String hint) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
    child: Row(children: [
      Expanded(child: TextField(
        controller: searchController,
        textInputAction: TextInputAction.search,
        onSubmitted: (value) => load(query: value.trim()),
        decoration: InputDecoration(
          hintText: hint,
          prefixIcon: const Icon(Icons.search),
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      )),
      IconButton(
        tooltip: 'Search',
        onPressed: () => load(query: searchController.text.trim()),
        icon: const Icon(Icons.search),
      ),
      IconButton(
        tooltip: 'Refresh',
        onPressed: () => load(query: searchController.text.trim()),
        icon: const Icon(Icons.refresh),
      ),
    ]),
  );

  Widget buildDashboard() => RefreshIndicator(
    onRefresh: load,
    child: ListView(padding: const EdgeInsets.all(12), children: [
      const Padding(
        padding: EdgeInsets.all(8),
        child: Text('Business overview', style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold)),
      ),
      metric('Total verified revenue', money(stats['totalRevenuePaise']), Icons.currency_rupee),
      metric('Approved payments', '${stats['verifiedPayments'] ?? 0}', Icons.verified),
      metric('Pending payments', '${stats['pendingPayments'] ?? 0}', Icons.hourglass_top),
      metric('Pending amount', money(stats['pendingAmountPaise']), Icons.pending_actions),
      metric('Rejected payments', '${stats['rejectedPayments'] ?? 0}', Icons.cancel_outlined),
      metric('Total wedding orders', '${stats['totalOrders'] ?? 0}', Icons.receipt_long),
      metric('Uploaded videos', '${stats['totalVideos'] ?? 0}', Icons.video_library),
      metric('Active share links', '${stats['activeShares'] ?? 0}', Icons.link),
      const Padding(
        padding: EdgeInsets.all(12),
        child: Text('Revenue is calculated from payment transactions marked verified.'),
      ),
    ]),
  );

  Widget buildHistory() => Column(children: [
    searchBar('Search email, payment ID or status'),
    Expanded(child: loading && rows.isEmpty
      ? const Center(child: CircularProgressIndicator())
      : RefreshIndicator(onRefresh: () => load(query: searchController.text.trim()), child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            if (rows.isEmpty) const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('No payment history found.'))),
            for (final raw in rows)
              Builder(builder: (context) {
                final item = Map<String, dynamic>.from(raw as Map);
                final status = (item['status'] ?? 'unknown').toString();
                final color = status == 'verified' ? Colors.green : status == 'pending' ? Colors.orange : Colors.red;
                return Card(child: ListTile(
                  title: Text(money(item['amount_paise']), style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text('${item['customer_email'] ?? 'Guest account'}\n${item['gateway'] ?? 'Payment'} • ${date(item['created_at'])}\nID: ${item['id']}'),
                  isThreeLine: true,
                  trailing: Chip(label: Text(status), side: BorderSide(color: color), visualDensity: VisualDensity.compact),
                ));
              }),
          ],
        ))),
  ]);

  Widget buildCustomers() => Column(children: [
    searchBar('Search customer email or ID'),
    Expanded(child: loading && rows.isEmpty
      ? const Center(child: CircularProgressIndicator())
      : RefreshIndicator(onRefresh: () => load(query: searchController.text.trim()), child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            if (rows.isEmpty) const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('No customers found.'))),
            for (final raw in rows)
              Builder(builder: (context) {
                final item = Map<String, dynamic>.from(raw as Map);
                return Card(child: ListTile(
                  leading: const CircleAvatar(child: Icon(Icons.person_outline)),
                  title: Text(item['email']?.toString() ?? 'Guest account'),
                  subtitle: Text('Orders: ${item['orders'] ?? 0} • Paid: ${item['paid_orders'] ?? 0}\nLast status: ${item['latest_status'] ?? '—'}\nCustomer ID: ${item['customer_id'] ?? ''}'),
                  isThreeLine: true,
                  trailing: Text(money(item['total_paid_paise']), style: const TextStyle(fontWeight: FontWeight.bold)),
                ));
              }),
          ],
        ))),
  ]);

  Widget buildVideos() => Column(children: [
    searchBar('Search customer, video name or order ID'),
    Expanded(child: loading && rows.isEmpty
      ? const Center(child: CircularProgressIndicator())
      : RefreshIndicator(onRefresh: () => load(query: searchController.text.trim()), child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            if (rows.isEmpty) const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('No videos found.'))),
            for (final raw in rows)
              Builder(builder: (context) {
                final item = Map<String, dynamic>.from(raw as Map);
                final bytes = (item['file_size_bytes'] as num?)?.toDouble() ?? 0;
                final size = bytes >= 1024 * 1024 * 1024
                    ? '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB'
                    : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
                final canShare = item['deleted_at'] == null && item['upload_status'] == 'uploaded' && item['payment_status'] == 'paid';
                return Card(child: Column(children: [
                  ListTile(
                    leading: const CircleAvatar(child: Icon(Icons.video_file)),
                    title: Text(item['original_filename']?.toString() ?? 'Wedding video'),
                    subtitle: Text('${item['customer_email'] ?? 'Guest account'}\nUpload: ${item['upload_status'] ?? '—'} • ${size}\nPayment: ${item['payment_status'] ?? '—'} • ${date(item['uploaded_at'] ?? item['created_at'])}\nOrder: ${item['order_id'] ?? ''}'),
                    isThreeLine: true,
                    trailing: item['deleted_at'] == null ? const Icon(Icons.check_circle_outline, color: Colors.green) : const Icon(Icons.delete_outline, color: Colors.grey),
                  ),
                  if (item['deleted_at'] == null) Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                    child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                      OutlinedButton.icon(
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('Remove from app'),
                        style: OutlinedButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
                        onPressed: () async {
                          final yes = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
                            title: const Text('Remove this video from the app?'),
                            content: const Text('This hides the video from Wedding Video Share and revokes its guest links. The customer’s Google Drive file will NOT be deleted. This cannot be undone from the Admin app.'),
                            actions: [
                              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Remove')),
                            ],
                          ));
                          if (yes != true || !context.mounted) return;
                          try {
                            final response = await Supabase.instance.client.functions.invoke('wedding-studio-admin', body: {'action': 'remove_video_from_app', 'videoId': item['id']});
                            final result = response.data as Map;
                            if (response.status != 200 || result['error'] != null) throw Exception(result['error'] ?? 'Unable to remove video');
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Video hidden from app; guest links revoked. Google Drive file kept.')));
                            await load(query: searchController.text.trim());
                          } catch (e) {
                            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
                          }
                        },
                      ),
                      const SizedBox(width: 8),
                      if (canShare) OutlinedButton.icon(
                        icon: const Icon(Icons.link),
                        label: const Text('Generate new guest link'),
                        onPressed: () async {
                          final yes = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
                            title: const Text('Generate a new link?'),
                            content: const Text('This creates a new guest link and PIN and replaces the current active link for this wedding order.'),
                            actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Continue'))],
                          ));
                          if (yes != true || !context.mounted) return;
                          try {
                            final response = await Supabase.instance.client.functions.invoke('manual-payment-admin', body: {'action': 'create_link', 'order_id': item['order_id'], 'customer_id': item['customer_id']});
                            final result = response.data as Map;
                            if (response.status != 200 || result['error'] != null) throw Exception(result['error'] ?? 'Unable to create link');
                            if (!context.mounted) return;
                            await showDialog<void>(context: context, builder: (c) => AlertDialog(
                              title: const Text('New guest link ready'),
                              content: SelectableText('Link:\n${result['shareUrl']}\n\n6-digit PIN: ${result['downloadPin']}'),
                              actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Close'))],
                            ));
                          } catch (e) {
                            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
                          }
                        },
                      ),
                    ]),
                  ),
                      icon: const Icon(Icons.link),
                      label: const Text('Generate new guest link'),
                      onPressed: () async {
                        final yes = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
                          title: const Text('Generate a new link?'),
                          content: const Text('This creates a new guest link and PIN and replaces the current active link for this wedding order.'),
                          actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Continue'))],
                        ));
                        if (yes != true || !context.mounted) return;
                        try {
                          final response = await Supabase.instance.client.functions.invoke('manual-payment-admin', body: {'action': 'create_link', 'order_id': item['order_id'], 'customer_id': item['customer_id']});
                          final result = response.data as Map;
                          if (response.status != 200 || result['error'] != null) throw Exception(result['error'] ?? 'Unable to create link');
                          if (!context.mounted) return;
                          await showDialog<void>(context: context, builder: (c) => AlertDialog(
                            title: const Text('New guest link ready'),
                            content: SelectableText('Link:\n${result['shareUrl']}\n\n6-digit PIN: ${result['downloadPin']}'),
                            actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Close'))],
                          ));
                        } catch (e) {
                          if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
                        }
                      },
                    ),
                  )),
                ]));
              }),
          ],
        ))),
  ]);

  Widget buildProfile() {
    final user = Supabase.instance.client.auth.currentUser;
    return ListView(padding: const EdgeInsets.all(16), children: [
      const SizedBox(height: 20),
      const CircleAvatar(radius: 38, child: Icon(Icons.admin_panel_settings, size: 40)),
      const SizedBox(height: 12),
      Center(child: Text(user?.email ?? 'Owner account', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
      Center(child: Text('Private Admin Account', style: TextStyle(color: Theme.of(context).colorScheme.secondary))),
      const SizedBox(height: 24),
      Card(child: ListTile(leading: const Icon(Icons.badge_outlined), title: const Text('Admin user ID'), subtitle: SelectableText(user?.id ?? '—'))),
      Card(child: ListTile(leading: const Icon(Icons.verified_user_outlined), title: const Text('Access'), subtitle: const Text('Owner-only account'))),
      Card(child: ListTile(
        leading: const Icon(Icons.notifications_active_outlined),
        title: const Text('Notification permission'),
        subtitle: const Text('Allow alerts for new payment requests'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          try {
            await FirebaseMessaging.instance.requestPermission(alert: true, badge: true, sound: true);
            final settings = await FirebaseMessaging.instance.getNotificationSettings();
            if (settings.authorizationStatus == AuthorizationStatus.denied) {
              throw Exception('Notifications are blocked. Open Android Settings > Apps > Owner Console > Notifications and turn Allow notifications ON.');
            }
            final currentUser = Supabase.instance.client.auth.currentUser;
            if (currentUser == null || currentUser.email?.toLowerCase() != 'ym6250067@gmail.com') {
              throw Exception('Please sign in with the owner account first.');
            }
            final token = await FirebaseMessaging.instance.getToken();
            if (token == null || token.isEmpty) throw Exception('Firebase could not create a phone notification token. Check internet and try again.');
            await Supabase.instance.client.from('admin_fcm_tokens').upsert({
              'user_id': currentUser.id,
              'fcm_token': token,
              'platform': 'android',
              'updated_at': DateTime.now().toIso8601String(),
            }, onConflict: 'fcm_token');
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Notifications enabled and this phone registered successfully.')));
          } catch (error) {
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(error.toString().replaceFirst('Exception: ', '')),
              duration: const Duration(seconds: 8),
            ));
          }
        },
      )),
      const SizedBox(height: 16),
      FilledButton.icon(
        onPressed: () => Supabase.instance.client.auth.signOut(),
        icon: const Icon(Icons.logout),
        label: const Text('Logout'),
        style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
      ),
      const Padding(
        padding: EdgeInsets.only(top: 20),
        child: Text('This screen does not change customer videos or payment records.', textAlign: TextAlign.center),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    if (error.isNotEmpty) {
      return Center(child: Padding(padding: const EdgeInsets.all(20), child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(error, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          FilledButton(onPressed: load, child: const Text('Try again')),
        ],
      )));
    }
    return switch (widget.section) {
      'history' => buildHistory(),
      'customers' => buildCustomers(),
      'videos' => buildVideos(),
      'profile' => buildProfile(),
      _ => buildDashboard(),
    };
  }
}
