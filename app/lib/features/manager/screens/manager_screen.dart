import 'package:flutter/material.dart';

import '../../auth/controllers/auth_controller.dart';
import '../../customer/models/customer_cart.dart' show formatRupees;
import '../controllers/manager_controller.dart';
import '../data/manager_repository.dart';
import '../models/manager_overview.dart';
import '../widgets/monitoring_card.dart';

class ManagerScreen extends StatefulWidget {
  const ManagerScreen({
    super.key,
    required this.auth,
    required this.repository,
  });
  final AuthController auth;
  final ManagerRepository repository;
  @override
  State<ManagerScreen> createState() => _ManagerScreenState();
}

class _ManagerScreenState extends State<ManagerScreen> {
  late final ManagerController _manager;
  @override
  void initState() {
    super.initState();
    _manager = ManagerController(widget.repository)..load();
  }

  @override
  void dispose() {
    _manager.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_manager, widget.auth]),
    builder: (context, child) => Scaffold(
      appBar: AppBar(title: const Text('SmartCart')),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                Text(
                  'Manager Dashboard',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                const SizedBox(height: 12),
                if (widget.auth.statusError != null) ...[
                  Card(
                    color: Theme.of(context).colorScheme.errorContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            widget.auth.statusError!,
                            style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer),
                          ),
                          OutlinedButton(
                            onPressed: widget.auth.isBusy ? null : widget.auth.retryAuthState,
                            child: Text(widget.auth.isBusy ? 'Checking…' : 'Retry account check'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                if (_manager.isDemo) ...[
                  const Text(
                    'Development demo • Sample monitoring data. No live SmartCart connection.',
                  ),
                  const SizedBox(height: 24),
                ],
                ..._content(context),
                const SizedBox(height: 24),
                if (widget.auth.error != null)
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      widget.auth.error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                OutlinedButton.icon(
                  onPressed: widget.auth.isBusy ? null : widget.auth.signOut,
                  icon: const Icon(Icons.logout),
                  label: Text(widget.auth.isBusy ? 'Signing out…' : 'Logout'),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  List<Widget> _heading(BuildContext context, String title) => [
    const SizedBox(height: 24),
    Text(title, style: Theme.of(context).textTheme.titleLarge),
    const SizedBox(height: 12),
  ];

  List<Widget> _content(BuildContext context) {
    switch (_manager.state) {
      case ManagerLoadState.loading:
        return [
          const Center(child: CircularProgressIndicator()),
          const SizedBox(height: 16),
          const Text('Loading manager data...'),
        ];
      case ManagerLoadState.error:
        return [
          Semantics(
            liveRegion: true,
            child: Text(
              _manager.error ??
                  'Unable to load manager data. Please try again.',
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(onPressed: _manager.load, child: const Text('Retry')),
        ];
      case ManagerLoadState.ready:
        final overview = _manager.overview!;
        return [
          Card.filled(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Wrap(
                spacing: 32,
                runSpacing: 16,
                children: [
                  Text(
                    'Active Carts: ${overview.activeCarts.length}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    _manager.isDemo
                        ? 'Alerts: ${overview.alerts.length}'
                        : 'Completed Sessions: ${overview.completedCarts.length}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ],
              ),
            ),
          ),
          ..._heading(context, 'Active Carts'),
          if (overview.activeCarts.isEmpty) const Text('No active carts'),
          ...overview.activeCarts.map((cart) => _sessionCard(context, cart)),
          if (!_manager.isDemo) ...[
            ..._heading(context, 'Completed Sessions'),
            if (overview.completedCarts.isEmpty)
              const Text('No completed sessions'),
            ...overview.completedCarts.map(
              (cart) => _sessionCard(context, cart),
            ),
          ],
          if (_manager.isDemo) ...[
            ..._heading(context, 'Alerts'),
            const Text('Repository-provided notices for review.'),
            const SizedBox(height: 12),
            if (overview.alerts.isEmpty) const Text('No alerts'),
            ...overview.alerts.map(
              (alert) => MonitoringCard(
                icon: Icons.info_outline,
                title: alert.severity,
                lines: [
                  'Cart ${alert.sessionId} · ${alert.status}',
                  alert.message,
                  formatManagerTime(context, alert.timestamp),
                ],
              ),
            ),
          ],
          ..._heading(context, 'Recent Activity'),
          if (overview.events.isEmpty) const Text('No recent activity'),
          ...overview.events.map(
            (event) => MonitoringCard(
              icon: Icons.history,
              title: event.label,
              lines: [
                _manager.isDemo
                    ? 'Cart ${event.sessionId}'
                    : 'Session ${event.sessionId}',
                event.message,
                if (!_manager.isDemo && event.eventType != null)
                  'Event: ${event.eventType}',
                formatManagerTime(context, event.timestamp),
              ],
            ),
          ),
        ];
    }
  }

  Widget _sessionCard(BuildContext context, ManagedCart cart) => MonitoringCard(
    title: _manager.isDemo
        ? 'Cart ${cart.sessionId}'
        : 'Session ${cart.sessionId}',
    lines: [
      if (!_manager.isDemo) ...[
        'Cart ID: ${cart.cartId ?? "Not assigned"}',
        'Customer UID: ${cart.customerUid ?? "Not assigned"}',
        if (cart.startTime != null)
          'Started: ${formatManagerTime(context, cart.startTime!)}',
        if (cart.endTime != null)
          'Completed: ${formatManagerTime(context, cart.endTime!)}',
      ],
      'Status: ${cart.status}',
      'Items: ${cart.itemCount}',
      'Bill: ${formatRupees(cart.totalPaise)}',
      if (cart.updatedAt != null)
        'Updated: ${formatManagerTime(context, cart.updatedAt!)}',
      if (!_manager.isDemo) ...[
        if (cart.items.isEmpty) 'No bill items',
        for (final item in cart.items)
          '${item.product.name} · Quantity: ${item.quantity} · Unit: ${formatRupees(item.unitPricePaise)} · Line: ${formatRupees(item.lineTotalPaise)}',
      ],
    ],
  );
}
