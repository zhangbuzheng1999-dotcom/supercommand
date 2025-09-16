// lib/pages/home_page.dart
import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';

import '../data/strategy_repo.dart';
import '../models/strategy.dart';
import '../services/ws_service.dart';
import 'settings_page.dart';
import 'strategy_editor_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();

  @override
  void initState() {
    super.initState();
    // 若已有 server+token，会在 WsService.connect() 内使用
    WsService.I.connect();
  }

  Future<void> _openSettings() async {
    final changed = await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const SettingsPage()),
    );
    if (changed == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('设置已更新')));
      await WsService.I.connect(); // 确保重新连接
    }
  }

  Future<void> _createAndOpen(BuildContext context) async {
    final result = await _showCreateDialog(context);
    if (result == null) return;
    final (title, engineId) = result;
    final id = await StrategyRepo.I.create(title: title, engineId: engineId);
    if (!mounted) return;
    Navigator.push(context, MaterialPageRoute(builder: (_) => StrategyEditorPage(id: id)));
  }

  Future<(String, String)?> _showCreateDialog(BuildContext context) async {
    final formKey = GlobalKey<FormState>();
    final titleCtrl = TextEditingController();
    final engCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('新建引擎'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: titleCtrl,
                decoration: const InputDecoration(labelText: '策略名称'),
                validator: (v) => (v == null || v.trim().isEmpty) ? '请输入策略名称' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: engCtrl,
                decoration: const InputDecoration(
                  labelText: 'engine id（与服务器一致）',
                ),
                validator: (v) => (v == null || v.trim().isEmpty) ? '请输入 engine id' : null,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(
            onPressed: () {
              if (formKey.currentState!.validate()) Navigator.pop(context, true);
            },
            child: const Text('创建'),
          ),
        ],
      ),
    );

    if (ok == true) return (titleCtrl.text.trim(), engCtrl.text.trim());
    return null;
  }

  Future<void> _confirmAndDelete(Box box, Strategy s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('删除引擎'),
        content: Text('确定删除 “${s.title}” 吗？此操作不可撤销。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton.tonal(
            style: FilledButton.styleFrom(foregroundColor: Colors.red),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok == true) {
      // 直接用 Hive Box 删除，避免依赖 StrategyRepo 额外 API
      await box.delete(s.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('已删除：${s.title}')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: _scaffoldKey,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.menu),
          tooltip: '打开引擎列表',
          onPressed: () => _scaffoldKey.currentState?.openDrawer(),
        ),
        title: const Text('我的引擎'),
        actions: [
          ValueListenableBuilder(
            valueListenable: WsService.I.connectedListenable,
            builder: (_, bool on, __) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6.0),
              child: Icon(Icons.circle, size: 12, color: on ? Colors.green : Colors.grey),
            ),
          ),
          IconButton(
            tooltip: '设置 / 连接服务器',
            icon: const Icon(Icons.settings),
            onPressed: _openSettings,
          ),
        ],
      ),
      drawer: Drawer(
        child: SafeArea(
          child: Column(
            children: [
              const ListTile(title: Text('引擎列表', style: TextStyle(fontWeight: FontWeight.bold))),
              Expanded(
                child: ValueListenableBuilder(
                  valueListenable: StrategyRepo.I.listenable(),
                  builder: (context, Box b, _) {
                    final items = StrategyRepo.I.listLatestFirst();
                    if (items.isEmpty) return const Center(child: Text('还没有引擎，点右下角 + 新建'));
                    return ListView.separated(
                      itemCount: items.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final s = items[i];
                        return ListTile(
                          leading: const Icon(Icons.description_outlined),
                          title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: s.engineId.isEmpty ? null : Text('engine: ${s.engineId}'),
                          trailing: IconButton(
                            tooltip: '删除这个引擎',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => _confirmAndDelete(b, s),
                          ),
                          onTap: () {
                            Navigator.pop(context);
                            Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => StrategyEditorPage(id: s.id)),
                            );
                          },
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _createAndOpen(context),
        child: const Icon(Icons.add),
      ),
      body: const Center(child: Text('左上角打开列表；右上角设置连接服务器；右下角 + 新建引擎')),
    );
  }
}
