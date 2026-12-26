import 'package:flutter/material.dart';

import '../common.dart';
import '../common/formatter/id_formatter.dart';
import 'managed_api.dart';
import 'managed_session.dart';

class ManagedDevicesPage extends StatefulWidget {
  const ManagedDevicesPage({Key? key}) : super(key: key);

  @override
  State<ManagedDevicesPage> createState() => _ManagedDevicesPageState();
}

class _ManagedDevicesPageState extends State<ManagedDevicesPage>
    with AutomaticKeepAliveClientMixin {
  final _searchController = TextEditingController();
  String _query = '';
  bool _signingOut = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_onSearchChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ManagedSession.instance.refreshDevices();
    });
  }

  @override
  void dispose() {
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchChanged() {
    final query = _searchController.text.trim().toLowerCase();
    if (query != _query) {
      setState(() => _query = query);
    }
  }

  List<ManagedDevice> _filteredDevices(List<ManagedDevice> devices) {
    if (_query.isEmpty) return devices;
    final compactQuery = _query.replaceAll(RegExp(r'\s+'), '');
    return devices.where((device) {
      final id = device.rustdeskId.replaceAll(RegExp(r'\s+'), '').toLowerCase();
      return device.name.toLowerCase().contains(_query) ||
          device.platform.toLowerCase().contains(_query) ||
          id.contains(compactQuery);
    }).toList();
  }

  Future<void> _signOut({bool clearServer = false}) async {
    if (_signingOut) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(translate('Logout')),
        content: Text(translate('logout_tip')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(translate('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(translate('Logout')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _signingOut = true);
    try {
      await ManagedSession.instance.logout(clearServer: clearServer);
    } finally {
      if (mounted) {
        setState(() => _signingOut = false);
      }
    }
  }

  Future<void> _connectById() async {
    final id = await showDialog<String>(
      context: context,
      builder: (context) => const _ConnectByIdDialog(),
    );
    if (!mounted || id == null || id.trim().isEmpty) return;
    connect(context, id.trim());
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return AnimatedBuilder(
      animation: ManagedSession.instance,
      builder: (context, _) {
        final session = ManagedSession.instance;
        return Container(
          color: Theme.of(context).colorScheme.surface,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 20, 16, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                translate('My devices'),
                                style:
                                    Theme.of(context).textTheme.headlineSmall,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                [
                                  if (session.user != null) session.user!.label,
                                  session.serverName,
                                ].where((e) => e.isNotEmpty).join(' · '),
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: translate('Refresh'),
                          onPressed: session.loadingDevices
                              ? null
                              : session.refreshDevices,
                          icon: session.loadingDevices
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.refresh),
                        ),
                        PopupMenuButton<String>(
                          enabled: !_signingOut,
                          onSelected: (value) {
                            if (value == 'change') {
                              _signOut(clearServer: true);
                            } else if (value == 'logout') {
                              _signOut();
                            }
                          },
                          itemBuilder: (context) => [
                            PopupMenuItem(
                              value: 'change',
                              child: Text(translate('Change server')),
                            ),
                            PopupMenuItem(
                              value: 'logout',
                              child: Text(translate('Logout')),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _searchController,
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: translate('Search'),
                              prefixIcon: const Icon(Icons.search),
                              border: const OutlineInputBorder(),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        OutlinedButton.icon(
                          onPressed: _signingOut ? null : _connectById,
                          icon: const Icon(Icons.dialpad),
                          label: Text(translate('Connect by ID')),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(child: _buildDevices(context, session)),
            ],
          ),
        );
      },
    );
  }

  Widget _buildDevices(BuildContext context, ManagedSession session) {
    final bindingError = session.deviceBindingError;
    if (bindingError != null) {
      return Column(
        children: [
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(24, 12, 24, 0),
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
      children: [
        if (session.devicesError != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
            color:
                Theme.of(context).colorScheme.errorContainer.withOpacity(0.45),
            child: Text(
              translate('Network error') + ': ' + session.devicesError!,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onErrorContainer,
              ),
            ),
          ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(24, 14, 24, 24),
            itemCount: devices.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, index) => _DeviceCard(
              device: devices[index],
              onConnect: () => connect(context, devices[index].rustdeskId),
            ),
          ),
        ),
      ],
    );
  }
}

class _DeviceCard extends StatelessWidget {
  const _DeviceCard({required this.device, required this.onConnect});

  final ManagedDevice device;
  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final details = <String>[
      if (device.platform.isNotEmpty) device.platform,
      if (device.lastSeen.isNotEmpty)
        '${translate('Last seen')}: ${device.lastSeen}',
    ];
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: theme.dividerColor.withOpacity(0.5)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: theme.colorScheme.primary.withOpacity(0.1),
              child: Icon(Icons.computer, color: theme.colorScheme.primary),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(device.name, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 4),
                  SelectableText(
                    formatID(device.rustdeskId),
                    style: theme.textTheme.bodyMedium,
                  ),
                  if (details.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      details.join(' · '),
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (device.online != null)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.circle,
                    size: 9,
                    color: device.online! ? Colors.green : theme.disabledColor,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    translate(device.online! ? 'Online' : 'Offline'),
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            const SizedBox(width: 12),
            FilledButton(
              onPressed: onConnect,
              child: Text(translate('Connect')),
            ),
          ],
        ),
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

class _ConnectByIdDialog extends StatefulWidget {
  const _ConnectByIdDialog({Key? key}) : super(key: key);

  @override
  State<_ConnectByIdDialog> createState() => _ConnectByIdDialogState();
}

class _ConnectByIdDialogState extends State<_ConnectByIdDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final id = _controller.text.trim();
    if (id.isNotEmpty) {
      Navigator.of(context).pop(id);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(translate('Connect by ID')),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          labelText: translate('Remote ID'),
          border: const OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(translate('Cancel')),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(translate('Connect')),
        ),
      ],
    );
  }
}
