import 'package:flutter/material.dart';

import '../common.dart';
import 'managed_api.dart';
import 'managed_session.dart';

class ManagedDevicesTab extends StatefulWidget {
  const ManagedDevicesTab({
    required this.viewType,
    required this.searchText,
    required this.cardBuilder,
    Key? key,
  }) : super(key: key);

  final int viewType;
  final String searchText;
  final Widget Function(ManagedDevice) cardBuilder;

  @override
  State<ManagedDevicesTab> createState() => _ManagedDevicesTabState();
}

class _ManagedDevicesTabState extends State<ManagedDevicesTab> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ManagedSession.instance.refreshDevices();
    });
  }

  List<ManagedDevice> _filteredDevices(List<ManagedDevice> devices) {
    final localId = ManagedSession.instance.localDeviceId;
    final visible =
        devices.where((device) => device.rustdeskId.trim() != localId).toList();
    final query = widget.searchText.trim().toLowerCase();
    if (query.isEmpty) return visible;
    final compactQuery = query.replaceAll(RegExp(r'\s+'), '');
    return visible.where((device) {
      final id = device.rustdeskId.replaceAll(RegExp(r'\s+'), '').toLowerCase();
      return device.name.toLowerCase().contains(query) ||
          device.alias.toLowerCase().contains(query) ||
          device.username.toLowerCase().contains(query) ||
          device.hostname.toLowerCase().contains(query) ||
          device.platform.toLowerCase().contains(query) ||
          id.contains(compactQuery);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: ManagedSession.instance,
      builder: (context, _) {
        final session = ManagedSession.instance;
        if (!session.loggedIn) {
          return _MessagePanel(
            icon: Icons.lock_outline,
            message: translate('Please log in'),
          );
        }
        return _buildDevices(context, session);
      },
    );
  }

  Widget _buildDevices(BuildContext context, ManagedSession session) {
    final bindingError = session.deviceBindingError;
    if (bindingError != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(0, 8, 0, 8),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(context)
                    .colorScheme
                    .errorContainer
                    .withOpacity(0.55),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.warning_amber_outlined,
                    size: 20,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(bindingError)),
                ],
              ),
            ),
          ),
          Expanded(child: _buildDeviceList(context, session)),
        ],
      );
    }
    return _buildDeviceList(context, session);
  }

  Widget _buildDeviceList(BuildContext context, ManagedSession session) {
    final devices = _filteredDevices(session.devices);
    if (session.devices.isEmpty && session.loadingDevices) {
      return const Center(child: CircularProgressIndicator());
    }
    if (session.devices.isEmpty && session.devicesError != null) {
      return _MessagePanel(
        icon: Icons.cloud_off_outlined,
        message: translate('Network error') + '\n' + session.devicesError!,
        actionLabel: translate('Retry'),
        onAction: session.refreshDevices,
      );
    }
    if (session.devices.isEmpty) {
      return _MessagePanel(
        icon: Icons.devices_other_outlined,
        message: translate('No devices'),
        actionLabel: translate('Refresh'),
        onAction: session.refreshDevices,
      );
    }
    if (devices.isEmpty) {
      return _MessagePanel(
        icon: Icons.search_off,
        message: translate('No devices'),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (session.devicesError != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 8),
            color:
                Theme.of(context).colorScheme.errorContainer.withOpacity(0.45),
            child: Text(
              translate('Network error') + ': ' + session.devicesError!,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onErrorContainer,
              ),
            ),
          ),
        Expanded(child: _buildDeviceCards(devices)),
      ],
    );
  }

  Widget _buildDeviceCards(List<ManagedDevice> devices) {
    if (widget.viewType == 2) {
      return ListView.builder(
        padding: const EdgeInsets.fromLTRB(0, 8, 0, 24),
        itemCount: devices.length,
        itemBuilder: (context, index) => Padding(
          padding: EdgeInsets.only(top: index == 0 ? 0 : 3, bottom: 3),
          child: SizedBox(
            height: 54,
            child: widget.cardBuilder(devices[index]),
          ),
        ),
      );
    }
    final cardHeight = widget.viewType == 0 ? 152.0 : 52.0;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 24),
      child: Wrap(
        spacing: 12,
        runSpacing: 6,
        children: [
          for (final device in devices)
            SizedBox(
              width: 220,
              height: cardHeight,
              child: widget.cardBuilder(device),
            ),
        ],
      ),
    );
  }
}

class _MessagePanel extends StatelessWidget {
  const _MessagePanel({
    required this.icon,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 46, color: Theme.of(context).disabledColor),
          const SizedBox(height: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Text(message, textAlign: TextAlign.center),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 14),
            OutlinedButton(
              onPressed: onAction,
              child: Text(actionLabel!),
            ),
          ],
        ],
      ),
    );
  }
}
