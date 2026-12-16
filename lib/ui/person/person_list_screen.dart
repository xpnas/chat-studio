import 'dart:async';
import 'package:flutter/material.dart';
import '../../data/person_models.dart';
import '../../data/protocol_capabilities.dart';
import '../../data/studio_api.dart';
import '../../l10n.dart';
import '../../state/app_controller.dart';
import '../../state/person_list_controller.dart';
import '../person_create_screen.dart';
import 'person_screen.dart';

class PersonListScreen extends StatefulWidget {
  const PersonListScreen({
    super.key,
    required this.app,
    this.controller,
    this.embedded = false,
    this.onOpen,
    this.showSearch = true,
    this.initialSearch = '',
    this.selectedSessionId,
  });
  final AppController app;
  final PersonListController? controller;
  final bool embedded;
  final ValueChanged<PersonConversation>? onOpen;
  final bool showSearch;
  final String initialSearch;
  final String? selectedSessionId;
  @override
  State<PersonListScreen> createState() => PersonListScreenState();
}

class PersonListScreenState extends State<PersonListScreen>
    with WidgetsBindingObserver {
  late final StudioApi api;
  late final PersonListController c;
  late final String token, server;
  late final Object account;
  final search = TextEditingController();
  Timer? debounce;
  @override
  void initState() {
    super.initState();
    final current = widget.app.api!;
    server = current.address.value;
    token = current.token;
    account = widget.app.account!.id;
    api = widget.controller?.api ?? widget.app.createAccountClient();
    c = widget.controller ?? PersonListController(api, account, valid);
    c.addListener(changed);
    widget.app.addListener(scopeChanged);
    WidgetsBinding.instance.addObserver(this);
    search.text = widget.initialSearch;
    unawaited(c.refresh(query: search.text));
  }

  bool valid() =>
      widget.app.authenticated &&
      widget.app.api?.address.value == server &&
      widget.app.api?.token == token &&
      widget.app.account?.id == account;
  void changed() {
    if (mounted) setState(() {});
  }

  void searchFor(String query) {
    if (!mounted || !valid()) return;
    search.text = query;
    unawaited(c.refresh(query: query));
  }

  Future<void> createConversation() async {
    if (!valid() || !AppController.botsEnabled) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final bot = await Navigator.push<PersonConversation>(
      context,
      MaterialPageRoute(
        builder: (_) => PersonCreateScreen(
          app: widget.app,
          api: api,
          account: account,
          valid: valid,
        ),
      ),
    );
    if (!mounted || !valid()) return;
    await c.refresh();
    if (bot != null && mounted && valid()) await open(bot);
  }

  void scopeChanged() {
    if (valid()) return;
    if (widget.embedded) {
      changed();
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route != null) Navigator.of(context).removeRoute(route);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(c.refresh());
  }

  @override
  void dispose() {
    debounce?.cancel();
    search.dispose();
    WidgetsBinding.instance.removeObserver(this);
    widget.app.removeListener(scopeChanged);
    c.removeListener(changed);
    if (widget.controller == null) {
      c.dispose();
      api.close();
    }
    super.dispose();
  }

  Future<void> open(PersonConversation bot) async {
    if (widget.onOpen != null) {
      widget.onOpen!(bot);
      return;
    }
    if (!AppController.botsEnabled) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          content: Text(context.tr('BOT 功能尚未通过此版本验收，请在 Studio 使用')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.tr('关闭')),
            ),
          ],
        ),
      );
      return;
    }
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => PersonScreen(app: widget.app, sessionId: bot.id),
      ),
    );
    if (mounted) await c.refresh();
  }

  @override
  Widget build(BuildContext context) {
    if (!valid()) return Center(child: Text(context.tr('账号已变化')));
    final body = Column(
      children: [
        if (!widget.embedded)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                onPressed: createConversation,
                icon: const Icon(Icons.add_rounded),
                label: Text(context.tr('新建对话')),
              ),
            ),
          ),
        if (widget.showSearch)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: TextField(
              controller: search,
              decoration: InputDecoration(
                hintText: context.tr('搜索 BOT'),
                prefixIcon: const Icon(Icons.search_rounded),
                isDense: true,
              ),
              onChanged: (query) {
                debounce?.cancel();
                debounce = Timer(
                  const Duration(milliseconds: 300),
                  () => c.refresh(query: query),
                );
              },
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 16, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  context.tr('BOT 对话'),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              IconButton(
                tooltip: context.tr('刷新记录'),
                onPressed: c.loading ? null : () => c.refresh(),
                icon: const Icon(Icons.refresh_rounded, size: 20),
              ),
            ],
          ),
        ),
        if (c.loading) const LinearProgressIndicator(minHeight: 2),
        if (c.error != null)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              c.capability == CapabilityState.unsupported
                  ? context.tr('服务端不支持 BOT，请在 Studio 升级后重试')
                  : context.tr(c.error!),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () => c.refresh(),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 20),
              children: [
                if (!c.loading && c.error == null && c.sessions.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Center(
                      child: Text(
                        context.tr(
                          c.search.isEmpty ? '还没有 BOT 对话，点击新建对话开始' : '没有找到相关对话',
                        ),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                for (final bot in c.sessions)
                  ListTile(
                    key: ValueKey('bot-history:${bot.id}'),
                    minTileHeight: 54,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 2,
                    ),
                    horizontalTitleGap: 10,
                    selected: widget.selectedSessionId == bot.id,
                    selectedTileColor: Theme.of(
                      context,
                    ).colorScheme.primaryContainer.withValues(alpha: .4),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    leading: Icon(
                      Icons.smart_toy_outlined,
                      size: 19,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                    title: Text(
                      bot.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      bot.profile,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    onTap: () => open(bot),
                  ),
                if (c.nextOffset != null)
                  TextButton(
                    onPressed: c.loading ? null : () => c.refresh(more: true),
                    child: Text(context.tr('加载更多')),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
    if (widget.embedded) return body;
    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('BOT 对话')),
        actions: [
          IconButton(
            onPressed: () => c.refresh(),
            icon: const Icon(Icons.refresh_rounded),
            tooltip: context.tr('刷新'),
          ),
        ],
      ),
      body: body,
    );
  }
}
