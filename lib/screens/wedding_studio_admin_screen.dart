import 'dart:async';
import 'package:flutter/material.dart';
import '../services/backend.dart';

class WeddingStudioAdminScreen extends StatefulWidget {
  const WeddingStudioAdminScreen({super.key});
  @override
  State<WeddingStudioAdminScreen> createState() => _WeddingStudioAdminScreenState();
}

class _WeddingStudioAdminScreenState extends State<WeddingStudioAdminScreen> {
  bool loading = true;
  String? error;
  Timer? _refreshTimer;
  DateTime? _lastUpdated;
  Map<String, dynamic> dashboard = {};
  List<Map<String, dynamic>> projects = [];
  List<Map<String, dynamic>> payments = [];
  List<Map<String, dynamic>> events = [];
  List<Map<String, dynamic>> tickets = [];
  List<Map<String, dynamic>> storage = [];

  Future<Map<String, dynamic>> _call(String action) async {
    final response = await supabase.functions.invoke(
      'wedding-studio-admin',
      body: {'action': action},
    );
    final data = response.data;
    if (response.status < 200 || response.status >= 300 || data is! Map || data['ok'] != true) {
      throw Exception(data is Map ? (data['error'] ?? 'Admin request failed') : 'Admin request failed');
    }
    return Map<String, dynamic>.from(data);
  }

  @override
  void initState() {
    super.initState();
    load();
    _refreshTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (mounted && !loading) load(showLoading: false);
    });
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  Future<void> load({bool showLoading = true}) async {
    if (showLoading) setState(() { loading = true; error = null; });
    try {
      final results = await Future.wait([
        _call('dashboard'), _call('projects'), _call('payments'), _call('support'), _call('storage'), _call('audit'),
      ]);
      if (!mounted) return;
      setState(() {
        dashboard = results[0];
        projects = List<Map<String, dynamic>>.from(results[1]['projects'] ?? []);
        payments = List<Map<String, dynamic>>.from(results[2]['payments'] ?? []);
        tickets = List<Map<String, dynamic>>.from(results[3]['tickets'] ?? []);
        storage = List<Map<String, dynamic>>.from(results[4]['storage'] ?? []);
        events = List<Map<String, dynamic>>.from(results[5]['events'] ?? []);
        _lastUpdated = DateTime.now();
        error = null;
      });
    } catch (e) {
      if (mounted && dashboard.isEmpty) setState(() => error = 'Admin access or data unavailable: $e');
    } finally {
      if (mounted && showLoading) setState(() => loading = false);
    }
  }

  String _rupees(dynamic paise) => '₹${(double.tryParse('${paise ?? 0}') ?? 0) / 100}';
  Future<void> _reviewPayment(Map<String,dynamic> payment, String action) async {
    final approved = action == 'approve';
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(approved ? 'Approve ₹290 payment?' : 'Reject payment?'),
        content: Text(approved
          ? 'This verifies the customer payment and starts the existing share-ready workflow.'
          : 'This marks the manual UPI payment as failed.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(approved ? 'Approve' : 'Reject')),
        ],
      ),
    );
    if (confirm != true) return;
    setState(() => loading = true);
    try {
      final response = await supabase.functions.invoke('manual-payment-admin', body: {
        'action': action,
        'payment_id': payment['id'],
      });
      final data = response.data;
      if (response.status < 200 || response.status >= 300 || data is! Map || data['ok'] != true) {
        throw Exception(data is Map ? (data['error'] ?? 'Payment review failed') : 'Payment review failed');
      }
      await load();
    } catch (e) {
      if (mounted) setState(() { loading = false; error = 'Payment review failed: $e'; });
    }
  }


  Future<void> _approveRazorpayPayment(Map<String,dynamic> payment) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Approve verified ₹290 Razorpay payment?'),
        content: const Text('Razorpay has already confirmed the ₹290 payment. Approving here unlocks the customer’s private video link and PIN.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Approve & unlock')),
        ],
      ),
    );
    if (confirm != true) return;
    setState(() => loading = true);
    try {
      final response = await supabase.functions.invoke('wedding-studio-admin', body: {
        'action': 'approve_razorpay_payment',
        'paymentId': payment['id'],
      });
      final data = response.data;
      if (response.status < 200 || response.status >= 300 || data is! Map || data['ok'] != true) {
        throw Exception(data is Map ? (data['error'] ?? 'Payment approval failed') : 'Payment approval failed');
      }
      await load();
    } catch (e) {
      if (mounted) setState(() { loading = false; error = 'Razorpay approval failed: $e'; });
    }
  }

  Future<void> _updateSupport(Map<String,dynamic> ticket) async {
    String status = ticket['status']?.toString() ?? 'open';
    final response = TextEditingController(text: ticket['admin_response']?.toString() ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, refresh) => AlertDialog(
        title: Text(ticket['subject']?.toString() ?? 'Support ticket'),
        content: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownButtonFormField<String>(
            initialValue: status,
            decoration: const InputDecoration(labelText: 'Ticket status'),
            items: const [
              DropdownMenuItem(value: 'open', child: Text('Open')),
              DropdownMenuItem(value: 'in_progress', child: Text('In progress')),
              DropdownMenuItem(value: 'resolved', child: Text('Resolved')),
            ],
            onChanged: (v) { if (v != null) refresh(() => status = v); },
          ),
          TextField(controller: response, minLines: 3, maxLines: 6, maxLength: 3000,
            decoration: const InputDecoration(labelText: 'Reply to customer')),
        ])),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save reply')),
        ],
      )),
    );
    if (ok == true) {
      setState(() => loading = true);
      try {
        final result = await supabase.functions.invoke('wedding-studio-admin', body: {
          'action': 'support_update', 'ticketId': ticket['id'], 'status': status, 'adminResponse': response.text.trim(),
        });
        final data = result.data;
        if (result.status < 200 || result.status >= 300 || data is! Map || data['ok'] != true) {
          throw Exception(data is Map ? (data['error'] ?? 'Support update failed') : 'Support update failed');
        }
        await load();
      } catch (e) {
        if (mounted) setState(() { loading = false; error = 'Support update failed: $e'; });
      }
    }
    response.dispose();
  }

  String _gb(dynamic bytes) {
    final value = double.tryParse('${bytes ?? 0}') ?? 0;
    return '${(value / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  @override
  Widget build(BuildContext context) {
    final modules = dashboard['modules'] is Map
        ? Map<String, dynamic>.from(dashboard['modules'] as Map)
        : <String, dynamic>{};
    final billing = dashboard['billing'] is Map
        ? Map<String, dynamic>.from(dashboard['billing'] as Map)
        : <String, dynamic>{};
    final usage = dashboard['usage'] is Map
        ? Map<String, dynamic>.from(dashboard['usage'] as Map)
        : <String, dynamic>{};
    final installDiagnostics = dashboard['installDiagnostics'] is Map
        ? Map<String, dynamic>.from(dashboard['installDiagnostics'] as Map)
        : <String, dynamic>{};
    final paymentNotifications = payments.where((p) => p['gateway'] == 'razorpay' && ['verified', 'failed'].contains(p['status'])).take(5).toList();
    return DefaultTabController(
      length: 6,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Wedding Studio Admin'),
          actions: [IconButton(onPressed: loading ? null : load, icon: const Icon(Icons.refresh))],
          bottom: const TabBar(isScrollable: true, tabs: [
            Tab(text: 'Overview'), Tab(text: 'Projects'), Tab(text: 'Billing'), Tab(text: 'Support'), Tab(text: 'Storage'), Tab(text: 'Audit'),
          ]),
        ),
        body: loading
            ? const Center(child: CircularProgressIndicator())
            : error != null
                ? Center(child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(error!, textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      FilledButton(onPressed: load, child: const Text('Retry')),
                    ]),
                  ))
                : TabBarView(children: [
                    ListView(padding: const EdgeInsets.all(16), children: [
                      if (_lastUpdated != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Text('Auto-updates every 60 seconds • Last updated ${TimeOfDay.fromDateTime(_lastUpdated!).format(context)}',
                            style: Theme.of(context).textTheme.bodySmall),
                        ),
                      const Text('App and sharing activity', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
                      Card(child: Column(children: [
                        ListTile(leading: const Icon(Icons.people_outline), title: const Text('Registered accounts'), trailing: Text('${usage['registeredUsers'] ?? 0}')),
                        ListTile(leading: const Icon(Icons.video_library_outlined), title: const Text('Videos uploaded'), trailing: Text('${usage['uploadedVideos'] ?? 0}')),
                        ListTile(leading: const Icon(Icons.link_outlined), title: const Text('Active private share links'), trailing: Text('${usage['activePrivateShareLinks'] ?? 0}')),
                        ListTile(leading: const Icon(Icons.download_outlined), title: const Text('Completed verified downloads'), trailing: Text('${usage['completedVerifiedDownloads'] ?? 0}')),
                        ListTile(leading: const Icon(Icons.download_for_offline_outlined), title: const Text('Download attempts'), trailing: Text('${usage['downloadAttempts'] ?? 0}')),
                      ])),
                      Card(child: ListTile(
                        leading: const Icon(Icons.phone_android_outlined),
                        title: const Text('APK install problems'),
                        subtitle: Text(installDiagnostics['trackingEnabled'] == true
                          ? 'Reported issues: ${installDiagnostics['reportedIssues'] ?? 0}'
                          : 'Not tracked yet — failures before first app launch cannot currently be counted.'),
                      )),
                      const SizedBox(height: 12),
                      const Text('Payment notifications', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
                      if (paymentNotifications.isEmpty)
                        const Card(child: ListTile(
                          leading: Icon(Icons.notifications_none),
                          title: Text('No Razorpay payment notifications yet'),
                          subtitle: Text('Verified and failed Razorpay payments will appear here. Refresh to check the latest status.'),
                        ))
                      else ...paymentNotifications.map((p) => Card(child: ListTile(
                        leading: Icon(
                          p['status'] == 'verified' ? Icons.check_circle : Icons.error_outline,
                          color: p['status'] == 'verified' ? Colors.green : Colors.red,
                        ),
                        title: Text(p['status'] == 'verified' ? 'Payment received • ${_rupees(p['amount_paise'])}' : 'Payment failed • ${_rupees(p['amount_paise'])}'),
                        subtitle: Text('${p['customerEmail'] ?? 'Customer'} • Razorpay • ${p['verified_at'] ?? p['created_at'] ?? ''}'),
                        trailing: const Icon(Icons.notifications_active_outlined),
                      ))),
                      const SizedBox(height: 12),
                      const Text('Module totals', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
                      ...modules.entries.map((e) => Card(child: ListTile(
                        title: Text(e.key.replaceAll('_', ' ').toUpperCase()),
                        trailing: Text('${e.value}', style: const TextStyle(fontWeight: FontWeight.bold)),
                      ))),
                      const SizedBox(height: 12),
                      const Text('₹290 share billing', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
                      Card(child: Column(children: [
                        ListTile(title: const Text('Total orders'), trailing: Text('${billing['orders'] ?? 0}')),
                        ListTile(title: const Text('Verified payments'), trailing: Text('${billing['verifiedPayments'] ?? 0}')),
                        ListTile(title: const Text('Pending payments'), trailing: Text('${billing['pendingPayments'] ?? 0}')),
                        ListTile(title: const Text('Verified revenue (all gateways)'), trailing: Text(_rupees(billing['revenuePaise']))),
                        ListTile(title: const Text('Razorpay confirmed payments'), trailing: Text('${billing['razorpayVerifiedPayments'] ?? 0}')),
                        ListTile(title: const Text('Razorpay revenue'), trailing: Text(_rupees(billing['razorpayRevenuePaise']))),
                      ])),
                    ]),
                    ListView.builder(
                      padding: const EdgeInsets.all(12),
                      itemCount: projects.length,
                      itemBuilder: (context, i) {
                        final p = projects[i];
                        return Card(child: ListTile(
                          title: Text(p['title']?.toString() ?? 'Wedding project'),
                          subtitle: Text('${p['customerEmail'] ?? 'Customer'} • ${p['status'] ?? 'active'}'),
                          trailing: Text((p['event_date'] ?? '').toString()),
                        ));
                      },
                    ),
                    ListView.builder(
                      padding: const EdgeInsets.all(12),
                      itemCount: payments.length,
                      itemBuilder: (context, i) {
                        final p = payments[i];
                        final pendingManual = p['gateway'] == 'manual_upi' && p['status'] == 'pending';
                        final pendingRazorpayApproval = p['gateway'] == 'razorpay' &&
                            p['status'] == 'verified' && p['orderPaymentStatus'] == 'pending_approval';
                        return Card(child: ListTile(
                          title: Text(_rupees(p['amount_paise'])),
                          subtitle: Text('${p['customerEmail'] ?? 'Customer'} • ${p['gateway'] ?? ''} • ${p['orderPaymentStatus'] ?? p['status'] ?? ''}'),
                          trailing: pendingRazorpayApproval
                              ? FilledButton(
                                  onPressed: () => _approveRazorpayPayment(p),
                                  child: const Text('Approve'),
                                )
                              : pendingManual
                                  ? Row(mainAxisSize: MainAxisSize.min, children: [
                                      IconButton(tooltip: 'Approve ₹290', onPressed: () => _reviewPayment(p, 'approve'), icon: const Icon(Icons.check_circle_outline, color: Colors.green)),
                                      IconButton(tooltip: 'Reject payment', onPressed: () => _reviewPayment(p, 'reject'), icon: const Icon(Icons.cancel_outlined, color: Colors.red)),
                                    ])
                                  : Text(p['status']?.toString() ?? ''),
                        ));
                      },
                    ),
                    ListView.builder(
                      padding: const EdgeInsets.all(12),
                      itemCount: tickets.length,
                      itemBuilder: (context, i) {
                        final t = tickets[i];
                        return Card(child: ListTile(
                          title: Text(t['subject']?.toString() ?? 'Support request'),
                          subtitle: Text('${t['customerEmail'] ?? 'Customer'} • ${t['status'] ?? 'open'}\n${t['message'] ?? ''}'),
                          isThreeLine: true,
                          trailing: IconButton(icon: const Icon(Icons.reply_outlined), tooltip: 'Reply / update status', onPressed: () => _updateSupport(t)),
                        ));
                      },
                    ),
                    ListView.builder(
                      padding: const EdgeInsets.all(12),
                      itemCount: storage.length,
                      itemBuilder: (context, i) {
                        final s = storage[i];
                        final connected = s['connected'] == true && s['quotaAvailable'] == true;
                        return Card(child: ListTile(
                          leading: Icon(connected ? Icons.cloud_done_outlined : Icons.cloud_off_outlined),
                          title: Text(s['email']?.toString() ?? 'Google Drive'),
                          subtitle: Text(connected
                            ? 'Used ${_gb(s['usageBytes'])} • Limit ${s['limitBytes'] == null ? 'Unlimited / not reported' : _gb(s['limitBytes'])}'
                            : (s['reason']?.toString() ?? 'Not connected')),
                          trailing: connected ? Text('${_gb(s['remainingBytes'])} free') : const Text('Unavailable'),
                        ));
                      },
                    ),
                    ListView.builder(
                      padding: const EdgeInsets.all(12),
                      itemCount: events.length,
                      itemBuilder: (context, i) {
                        final e = events[i];
                        return Card(child: ListTile(
                          title: Text(e['event_type']?.toString() ?? 'Event'),
                          subtitle: Text('${e['created_at'] ?? ''}'),
                        ));
                      },
                    ),
                  ]),
      ),
    );
  }
}
