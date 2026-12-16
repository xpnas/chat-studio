import 'dart:async';
import 'package:flutter/material.dart';
import '../l10n.dart';
import '../state/app_controller.dart';
import 'management/diagnostics_tab.dart';
import 'management/management_controller.dart';
import 'management/models_tab.dart';
import 'management/runtime_agents_tab.dart';
import 'management/settings_tab.dart';
import 'theme.dart';

class ManagementScreen extends StatefulWidget {
  const ManagementScreen({super.key, required this.controller});
  final AppController controller;

  @override
  State<ManagementScreen> createState() => _ManagementScreenState();
}

class _ManagementScreenState extends State<ManagementScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 4, vsync: this);
  late final ManagementController _controller = ManagementController(
    app: widget.controller,
  );

  @override
  void initState() {
    super.initState();
    _tabs.addListener(_onTabChanged);
    unawaited(_controller.loadTab(0));
  }

  void _onTabChanged() {
    if (!mounted) return;
    setState(() {});
    if (!_tabs.indexIsChanging) {
      unawaited(_controller.loadTab(_tabs.index));
    }
  }

  @override
  void dispose() {
    _tabs.removeListener(_onTabChanged);
    _tabs.dispose();
    _controller.dispose();
    super.dispose();
  }

  Widget _tabBody(int index, Widget child) {
    if (_controller.isTabLoading(index) && !_controller.isTabLoaded(index)) {
      return const Center(child: CircularProgressIndicator());
    }
    return child;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final activeIndex = _tabs.index;
      final activeError = _controller.tabError(activeIndex);
      final loadingCurrent = _controller.isTabLoading(activeIndex);
      return Scaffold(
        appBar: AppBar(
          title: Text(context.tr("服务管理")),
          actions: [
            IconButton(
              tooltip: context.tr("刷新当前页面数据"),
              onPressed: loadingCurrent
                  ? null
                  : () => _controller.loadTab(activeIndex, force: true),
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
          bottom: TabBar(
            controller: _tabs,
            isScrollable: true,
            onTap: (index) => unawaited(_controller.loadTab(index)),
            tabs: [
              const Tab(icon: Icon(Icons.smart_toy_outlined), text: 'Agent'),
              Tab(icon: const Icon(Icons.hub_outlined), text: context.tr("模型")),
              Tab(
                icon: const Icon(Icons.monitor_heart_outlined),
                text: context.tr("诊断"),
              ),
              Tab(icon: const Icon(Icons.tune_rounded), text: context.tr("设置")),
            ],
          ),
        ),
        body: Column(
          children: [
            if (activeError != null)
              ErrorNotice(
                message: activeError,
                onDismiss: () => _controller.clearTabError(activeIndex),
              ),
            Expanded(
              child: TabBarView(
                controller: _tabs,
                children: [
                  _tabBody(0, RuntimeAgentsTab(controller: _controller)),
                  _tabBody(1, ModelsTab(controller: _controller)),
                  _tabBody(2, DiagnosticsTab(controller: _controller)),
                  _tabBody(3, SettingsTab(controller: _controller)),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
}
