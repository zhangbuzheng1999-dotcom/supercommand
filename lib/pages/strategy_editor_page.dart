// lib/pages/strategy_editor_page.dart
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../data/strategy_repo.dart';
import '../models/strategy.dart';
import '../services/ws_service.dart';

class StrategyEditorPage extends StatefulWidget {
  final String id;
  const StrategyEditorPage({super.key, required this.id});

  @override
  State<StrategyEditorPage> createState() => _StrategyEditorPageState();
}

class _StrategyEditorPageState extends State<StrategyEditorPage>
    with SingleTickerProviderStateMixin {
  Strategy? _s;

  late final TabController _tab;
  StreamSubscription? _sub;

  // 显示用 epoch/seq（仅在实时 Tab 展示）
  int _epoch = 0;
  int _seq = 0;

  // 顶部：引擎开关（仅本地 UI 状态；真实状态以后可由事件同步）
  bool _engineOn = false;

  // ======= 实时：订单 / 持仓（字典合并，避免重复） =========
  final Map<String, Map<String, dynamic>> _orderMap = {};
  final List<String> _orderKeys = []; // 到达顺序
  final Map<String, Map<String, dynamic>> _posMap = {};
  final List<String> _posKeys = [];

  // ======= 实时 Orders 分页 & 滚动 =========
  final _orderHCtrl = ScrollController();
  int _orderPage = 0;
  final int _orderPageSize = 5;

  // ======= 实时 Positions 分页 & 滚动 =========
  final _posHCtrl = ScrollController();
  int _posPage = 0;
  final int _posPageSize = 5;

  // ======= 日志页 =========
  DateTime? _pickedDate;
  final Set<String> _levels = {'INFO', 'WARNING', 'ERROR'};
  final _kwCtrl = TextEditingController();
  final _pathCtrl = TextEditingController();
  final _limitCtrl = TextEditingController(text: '200');
  int _limit = 200;
  List<String> _logLines = [];
  bool _querying = false;
  bool _filtersOpen = false;

  // ======= 历史订单页（order.query）=========
  final _histStartCtrl = TextEditingController(); // 'YYYY-MM-DD HH:MM:SS' 或空
  final _histEndCtrl = TextEditingController();   // 同上
  final _histLimitCtrl = TextEditingController(text: '200');
  bool _histQuerying = false;
  final _histHCtrl = ScrollController();
  final List<Map<String, dynamic>> _histOrders = [];
  int _histPage = 0;
  final int _histPageSize = 5;

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 3, vsync: this);
    // ⭐ 监听 Tab 切换，用于条件渲染状态栏
    _tab.addListener(() {
      if (mounted) setState(() {});
    });

    _s = StrategyRepo.I.getById(widget.id);
    _sub = WsService.I.events.listen(_onWsEvent);

    _limitCtrl.addListener(() {
      final n = int.tryParse(_limitCtrl.text) ?? _limit;
      _limit = n.clamp(1, 10000);
    });

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final eng = _s?.engineId.trim() ?? '';
      if (eng.isEmpty) return;
      try {
        await WsService.I.connect();
        await WsService.I.ensureSubscribedEngine(eng);
        await WsService.I.requestSnapshot(eng);
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('连接失败：$e')),
        );
      }
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _tab.dispose();
    _orderHCtrl.dispose();
    _posHCtrl.dispose();
    _histHCtrl.dispose();
    _kwCtrl.dispose();
    _pathCtrl.dispose();
    _limitCtrl.dispose();
    _histStartCtrl.dispose();
    _histEndCtrl.dispose();
    _histLimitCtrl.dispose();
    super.dispose();
  }

  // ====== 合并策略（实时）======
  String _orderKeyOf(Map m) {
    final k = m['vt_orderid'] ?? m['orderid'];
    if (k != null && '$k'.isNotEmpty) return '$k';
    final sym = m['vt_symbol'] ?? m['symbol'] ?? '';
    final ref = m['reference'] ?? '';
    final dt  = m['datetime'] ?? '';
    return '$sym|$ref|$dt';
  }

  void _mergeOrder(Map<String, dynamic> od) {
    final key = _orderKeyOf(od);
    final exists = _orderMap.containsKey(key);
    _orderMap[key] = od;
    if (!exists) _orderKeys.add(key);
  }

  String _posKeyOf(Map m) => '${m['vt_positionid'] ?? ''}';

  void _mergePosition(Map<String, dynamic> pd) {
    final key = _posKeyOf(pd);
    if (key.isEmpty) return;
    final exists = _posMap.containsKey(key);
    _posMap[key] = pd;
    if (!exists) _posKeys.add(key);
  }

  // ====== 事件处理 ======
  void _onWsEvent(WsEvent e) {
    final eng = _s?.engineId.trim() ?? '';
    if (e.engine != eng) return;

    final ep = e.payload['epoch'] as int? ?? 0;
    final sq = e.payload['seq'] as int? ?? 0;
    _epoch = ep;
    _seq = sq;

    if (e.type == 'snapshot') {
      final d = (e.payload['data'] as Map?) ?? {};
      final orders = (d['orders'] as List?) ?? const [];
      final positions = (d['positions'] as List?) ?? const [];

      _orderMap.clear(); _orderKeys.clear();
      for (final m in orders.cast<Map>()) {
        _mergeOrder(m.cast<String, dynamic>());
      }

      _posMap.clear(); _posKeys.clear();
      for (final m in positions.cast<Map>()) {
        _mergePosition(m.cast<String, dynamic>());
      }

      _orderPage = _lastOrderPageIndex();
      _posPage   = _lastPosPageIndex();
    } else if (e.type == 'order') {
      final od = (e.payload['data'] as Map?)?.cast<String, dynamic>() ?? {};
      _mergeOrder(od);
      const cap = 50000;
      if (_orderKeys.length > cap) {
        final cut = _orderKeys.length - cap;
        for (var i = 0; i < cut; i++) {
          _orderMap.remove(_orderKeys[i]);
        }
        _orderKeys.removeRange(0, cut);
      }
      _orderPage = _lastOrderPageIndex();
    } else if (e.type == 'position') {
      final pd = (e.payload['data'] as Map?)?.cast<String, dynamic>() ?? {};
      _mergePosition(pd);
      _posPage = _lastPosPageIndex();
    } else if (e.type == 'log') {
      final d = (e.payload['data'] as Map?) ?? {};
      final lines = (d['lines'] as List?)?.cast<String>() ?? const <String>[];
      _logLines = lines;
      if (_tab.index != 1) _tab.animateTo(1);
    } else if (e.type == 'orders') {
      // 历史订单查询返回
      final d = (e.payload['data'] as Map?) ?? {};
      final items = (d['orders'] as List?) ?? const [];
      _histOrders
        ..clear()
        ..addAll(items.cast<Map>().map((m) => m.cast<String, dynamic>()));
      _histPage = _lastHistPageIndex();
      if (_tab.index != 2) _tab.animateTo(2);
    }

    if (mounted) setState(() {});
  }

  // ------- 实时 Orders 分页 -------
  int get _orderCount => _orderKeys.length;
  int _orderPageCount() => (_orderCount + _orderPageSize - 1) ~/ _orderPageSize;
  int _lastOrderPageIndex() => math.max(0, _orderPageCount() - 1);
  void _gotoPrevOrderPage() {
    if (_orderPage > 0) {
      setState(() => _orderPage--);
      _orderHCtrl.jumpTo(0);
    }
  }
  void _gotoNextOrderPage() {
    final last = _lastOrderPageIndex();
    if (_orderPage < last) {
      setState(() => _orderPage++);
      _orderHCtrl.jumpTo(0);
    }
  }
  List<Map<String, dynamic>> _ordersOnCurrentPage() {
    if (_orderCount == 0) return const [];
    final start = _orderPage * _orderPageSize;
    final end = math.min(start + _orderPageSize, _orderCount);
    final keys = _orderKeys.sublist(start, end);
    return [for (final k in keys) _orderMap[k]!];
  }

  // ------- 实时 Positions 分页 -------
  int get _posCount => _posKeys.length;
  int _posPageCount() => (_posCount + _posPageSize - 1) ~/ _posPageSize;
  int _lastPosPageIndex() => math.max(0, _posPageCount() - 1);
  void _gotoPrevPosPage() {
    if (_posPage > 0) setState(() => _posPage--);
  }
  void _gotoNextPosPage() {
    final last = _lastPosPageIndex();
    if (_posPage < last) setState(() => _posPage++);
  }
  List<Map<String, dynamic>> _positionsOnCurrentPage() {
    if (_posCount == 0) return const [];
    final start = _posPage * _posPageSize;
    final end = math.min(start + _posPageSize, _posCount);
    final keys = _posKeys.sublist(start, end);
    return [for (final k in keys) _posMap[k]!];
  }

  // ===== 顶部 AppBar：左侧页面名 + engine 芯片 + 引擎开关 =====
  PreferredSizeWidget _buildAppBar() {
    final title = _s?.title ?? 'strategy';
    final eng = _s?.engineId ?? '';

    final chip = InputChip(
      label: Text('engine: $eng', style: const TextStyle(fontSize: 12.5)),
      avatar: const Icon(Icons.memory, size: 16),
      onPressed: _editEngineId,
      onDeleted: _editEngineId,
      deleteIcon: const Icon(Icons.edit, size: 14),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
    );

    return AppBar(
      centerTitle: false,
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title),
          const SizedBox(width: 12),
          chip,
          const SizedBox(width: 12),
          _engineSwitch(), // 引擎开关
        ],
      ),
      bottom: TabBar(
        controller: _tab,
        tabs: const [
          Tab(text: '实时数据'),
          Tab(text: '日志'),
          Tab(text: '历史订单'),
        ],
      ),
    );
  }

  // 引擎开关（发送 engine.switch，data: {"on": true/false}）
  Widget _engineSwitch() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('引擎', style: TextStyle(fontSize: 12.5)),
        const SizedBox(width: 6),
        Switch.adaptive(
          value: _engineOn,
          onChanged: (v) async {
            final eng = _s?.engineId.trim() ?? '';
            if (eng.isEmpty) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('请先填写 engine id')),
              );
              return;
            }
            final old = _engineOn;
            setState(() => _engineOn = v); // 乐观更新
            try {
              await WsService.I.sendEngineCommand(
                engine: eng,
                cmd: 'engine.switch',
                data: {'on': v}, // 明确包含 on: true/false
              );
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(v ? '已发送开启引擎' : '已发送关闭引擎')),
              );
            } catch (e) {
              if (!mounted) return;
              setState(() => _engineOn = old); // 回滚
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('操作失败：$e')),
              );
            }
          },
        ),
      ],
    );
  }

  Future<void> _editEngineId() async {
    final ctrl = TextEditingController(text: _s?.engineId ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('修改 engine id'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            labelText: 'engine id',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('保存')),
        ],
      ),
    );
    if (ok == true) {
      final newId = ctrl.text.trim();
      _orderMap.clear(); _orderKeys.clear(); _posMap.clear(); _posKeys.clear();
      _orderPage = 0; _posPage = 0; _epoch = 0; _seq = 0;
      _histOrders.clear(); _histPage = 0;
      _engineOn = false; // 切换引擎时重置本地开关显示
      final s = _s!..engineId = newId;
      await StrategyRepo.I.upsert(s);
      if (mounted) setState(() {});
      if (newId.isNotEmpty) {
        await WsService.I.ensureSubscribedEngine(newId);
        await WsService.I.requestSnapshot(newId);
      }
    }
  }

  // ===== Tabs 下方工具行：刷新订单持仓 + 连接状态（仅实时页显示） =====
  Widget _statusBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Row(
        children: [
          FilledButton.tonalIcon(
            onPressed: () async {
              final id = _s?.engineId.trim() ?? '';
              if (id.isEmpty) return;
              try {
                await WsService.I.requestSnapshot(id);
                if (!mounted) return;
                ScaffoldMessenger.of(context)
                    .showSnackBar(const SnackBar(content: Text('已刷新订单持仓')));
              } catch (e) {
                if (!mounted) return;
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text('刷新失败：$e')));
              }
            },
            icon: const Icon(Icons.refresh),
            label: const Text('刷新订单持仓'),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: ValueListenableBuilder<bool>(
              valueListenable: WsService.I.connectedListenable,
              builder: (_, on, __) => Row(
                mainAxisAlignment: MainAxisAlignment.start,
                children: [
                  Icon(Icons.circle, size: 10, color: on ? Colors.green : Colors.grey),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      on ? '连接正常  epoch=$_epoch  seq=$_seq' : '未连接',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ====== 订单操作 ======
  String _orderIdOf(Map<String, dynamic> m) => '${m['vt_orderid'] ?? m['orderid'] ?? ''}';

  void _showOrderActions(Map<String, dynamic> row) async {
    final id = _orderIdOf(row);
    if (id.isEmpty) return;
    await showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text('订单 $id', style: const TextStyle(fontWeight: FontWeight.bold))),
            ListTile(
              leading: const Icon(Icons.cancel),
              title: const Text('取消订单'),
              onTap: () async {
                Navigator.pop(context);
                await _cancelOrder(id);
              },
            ),
            ListTile(
              leading: const Icon(Icons.edit),
              title: const Text('修改订单'),
              onTap: () async {
                Navigator.pop(context);
                await _modifyOrderDialog(id);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _cancelOrder(String vtOrderId) async {
    final eng = _s?.engineId.trim() ?? '';
    if (eng.isEmpty) return;
    await WsService.I.sendEngineCommand(
      engine: eng,
      cmd: 'order.cancel',
      data: {'vt_orderid': vtOrderId},
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已发送取消订单')));
  }

  Future<void> _modifyOrderDialog(String vtOrderId) async {
    final qtyCtrl = TextEditingController();
    final pxCtrl  = TextEditingController();
    final trgCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('修改订单'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('vt_orderid: $vtOrderId'),
            const SizedBox(height: 8),
            TextField(
              controller: qtyCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: false),
              decoration: const InputDecoration(labelText: 'qty（可空）', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: pxCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: false),
              decoration: const InputDecoration(labelText: 'price（可空）', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: trgCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: false),
              decoration: const InputDecoration(labelText: 'trigger_price（可空）', border: OutlineInputBorder()),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('提交')),
        ],
      ),
    );
    if (ok == true) {
      final eng = _s?.engineId.trim() ?? '';
      if (eng.isEmpty) return;
      final data = <String, dynamic>{'vt_orderid': vtOrderId};
      final q = double.tryParse(qtyCtrl.text.trim());
      final p = double.tryParse(pxCtrl.text.trim());
      final t = double.tryParse(trgCtrl.text.trim());
      if (q != null) data['qty'] = q;
      if (p != null) data['price'] = p;
      if (t != null) data['trigger_price'] = t;
      await WsService.I.sendEngineCommand(engine: eng, cmd: 'order.modify', data: data);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已发送修改订单')));
    }
  }

  // ====== 持仓操作 ======
  String _posIdOf(Map<String, dynamic> m) => '${m['vt_positionid'] ?? ''}';

  void _showPositionActions(Map<String, dynamic> row) async {
    final id = _posIdOf(row);
    if (id.isEmpty) return;
    await showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text('持仓 $id', style: const TextStyle(fontWeight: FontWeight.bold))),
            ListTile(
              leading: const Icon(Icons.close_fullscreen),
              title: const Text('平仓'),
              onTap: () async {
                Navigator.pop(context);
                await _closePositionDialog(id);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _closePositionDialog(String vtPositionId) async {
    final qtyCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('平仓'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('vt_positionid: $vtPositionId'),
            const SizedBox(height: 8),
            TextField(
              controller: qtyCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: false),
              decoration: const InputDecoration(
                labelText: 'qty（可空=全平）',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('提交')),
        ],
      ),
    );
    if (ok == true) {
      final eng = _s?.engineId.trim() ?? '';
      if (eng.isEmpty) return;
      final data = <String, dynamic>{'vt_positionid': vtPositionId};
      final q = double.tryParse(qtyCtrl.text.trim());
      if (q != null) data['qty'] = q;
      await WsService.I.sendEngineCommand(engine: eng, cmd: 'position.close', data: data);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已发送平仓')));
    }
  }

  // ====== 上半区：实时 Orders（横向滚动 + 分页 + 操作列）======
  Widget _ordersPanel(BoxConstraints outer) {
    final pageOrders = _ordersOnCurrentPage();

    if (pageOrders.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _ordersHeader(),
          Expanded(
            child: Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 8, left: 8, right: 8),
              decoration: BoxDecoration(
                border: Border.all(color: Colors.black12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Center(child: Text('（无订单数据）')),
            ),
          ),
        ],
      );
    }

    // 动态列（不包含“操作”列）
    final Set<String> colSet = {};
    for (final m in pageOrders) {
      colSet.addAll(m.keys.map((e) => e.toString()));
    }
    final commonOrderCols = <String>[
      'vt_orderid','orderid','vt_symbol','symbol','exchange',
      'direction','offset','type','status',
      'price','volume','traded','avgFillPrice',
      'trigger_price','reference','datetime',
    ];
    final rest = colSet.difference(commonOrderCols.toSet()).toList()..sort();
    final cols = [...commonOrderCols.where(colSet.contains), ...rest];

    String _fmt(dynamic v) {
      if (v == null) return '';
      if (v is num || v is bool) return v.toString();
      if (v is String) return v;
      return jsonEncode(v);
    }

    final dataColumns = <DataColumn>[
      const DataColumn(label: Text('操作', style: TextStyle(fontWeight: FontWeight.w600))),
      ...cols.map((k) => DataColumn(
        label: Text(k, style: const TextStyle(fontWeight: FontWeight.w600)),
      )),
    ];

    final dataRows = pageOrders.map((row) {
      return DataRow(
        cells: [
          DataCell(
            IconButton(
              icon: const Icon(Icons.more_horiz),
              tooltip: '操作',
              onPressed: () => _showOrderActions(row),
            ),
          ),
          for (final k in cols)
            DataCell(
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 80),
                child: Text(
                  _fmt(row[k]),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              onTap: (k == 'vt_orderid' || k == 'orderid')
                  ? () => _showOrderActions(row)
                  : null,
            ),
        ],
      );
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _ordersHeader(),
        Expanded(
          child: Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 8, left: 8, right: 8),
            decoration: BoxDecoration(
              border: Border.all(color: Colors.black12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: LayoutBuilder(
              builder: (context, cst) {
                return Scrollbar(
                  controller: _orderHCtrl,
                  thumbVisibility: true,
                  notificationPredicate: (n) => n.metrics.axis == Axis.horizontal,
                  child: SingleChildScrollView(
                    controller: _orderHCtrl,
                    scrollDirection: Axis.horizontal,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minWidth: cst.maxWidth),
                      child: SingleChildScrollView(
                        child: DataTable(
                          columns: dataColumns,
                          rows: dataRows,
                          dataRowMinHeight: 36,
                          dataRowMaxHeight: 64,
                          headingRowHeight: 40,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _ordersHeader() {
    final pageCnt = _orderPageCount();
    final start = _orderCount == 0 ? 0 : (_orderPage * _orderPageSize + 1);
    final end = math.min((_orderPage + 1) * _orderPageSize, _orderCount);

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
      child: Row(
        children: [
          Text(
            'Orders（$_orderCount）',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          const Spacer(),
          Text('$start - $end / $_orderCount'),
          const SizedBox(width: 8),
          IconButton(
            icon: const Icon(Icons.chevron_left),
            tooltip: '上一页',
            onPressed: _orderPage > 0 ? _gotoPrevOrderPage : null,
          ),
          Text('${_orderPage + 1} / ${pageCnt == 0 ? 1 : pageCnt}'),
          IconButton(
            icon: const Icon(Icons.chevron_right),
            tooltip: '下一页',
            onPressed: (_orderPage < math.max(0, pageCnt - 1))
                ? _gotoNextOrderPage
                : null,
          ),
        ],
      ),
    );
  }

  // ====== 下半区：Positions（DataTable + 分页 + 操作列）======
  Widget _positionsPanel() {
    final pageItems = _positionsOnCurrentPage();

    final commonCols = <String>[
      'vt_positionid','vt_symbol','symbol','exchange',
      'direction','volume','frozen','price','pnl','yd_volume','margin',
    ];

    final Set<String> colSet = {};
    for (final m in pageItems) {
      colSet.addAll(m.keys.map((e) => e.toString()));
    }
    final rest = colSet.difference(commonCols.toSet()).toList()..sort();
    final cols = [...commonCols.where(colSet.contains), ...rest];

    String _fmt(dynamic v) {
      if (v == null) return '';
      if (v is num || v is bool) return v.toString();
      if (v is String) return v;
      return jsonEncode(v);
    }

    final dataColumns = <DataColumn>[
      const DataColumn(label: Text('操作', style: TextStyle(fontWeight: FontWeight.w600))),
      ...cols.map((k) => DataColumn(
        label: Text(k, style: const TextStyle(fontWeight: FontWeight.w600)),
      )),
    ];

    final rows = pageItems.map((m) {
      return DataRow(
        cells: [
          DataCell(
            IconButton(
              icon: const Icon(Icons.more_horiz),
              tooltip: '操作',
              onPressed: () => _showPositionActions(m),
            ),
          ),
          for (final k in cols)
            DataCell(
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 80),
                child: Text(_fmt(m[k]), maxLines: 2, overflow: TextOverflow.ellipsis),
              ),
              onTap: (k == 'vt_positionid') ? () => _showPositionActions(m) : null,
            ),
        ],
      );
    }).toList();

    final pageCnt = _posPageCount();
    final start = _posCount == 0 ? 0 : (_posPage * _posPageSize + 1);
    final end = math.min((_posPage + 1) * _posPageSize, _posCount);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
          child: Row(
            children: [
              Text('Positions（$_posCount）', style: const TextStyle(fontWeight: FontWeight.bold)),
              const Spacer(),
              Text('$start - $end / $_posCount'),
              const SizedBox(width: 8),
              IconButton(
                icon: const Icon(Icons.chevron_left),
                tooltip: '上一页',
                onPressed: _posPage > 0 ? _gotoPrevPosPage : null,
              ),
              Text('${_posPage + 1} / ${pageCnt == 0 ? 1 : pageCnt}'),
              IconButton(
                icon: const Icon(Icons.chevron_right),
                tooltip: '下一页',
                onPressed: (_posPage < math.max(0, pageCnt - 1))
                    ? _gotoNextPosPage
                    : null,
              ),
            ],
          ),
        ),
        Expanded(
          child: Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 8, left: 8, right: 8),
            decoration: BoxDecoration(
              border: Border.all(color: Colors.black12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: pageItems.isEmpty
                ? const Center(child: Text('（无持仓数据）'))
                : LayoutBuilder(
              builder: (context, cst) => Scrollbar(
                controller: _posHCtrl,
                thumbVisibility: true,
                notificationPredicate: (n) => n.metrics.axis == Axis.horizontal,
                child: SingleChildScrollView(
                  controller: _posHCtrl,
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minWidth: cst.maxWidth),
                    child: SingleChildScrollView(
                      child: DataTable(
                        columns: dataColumns,
                        rows: rows,
                        dataRowMinHeight: 36,
                        dataRowMaxHeight: 64,
                        headingRowHeight: 40,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ===== 实时 Tab：上下两块 =====
  Widget _tabRealtime() {
    return Padding(
      padding: const EdgeInsets.all(8),
      child: Column(
        children: [
          Expanded(
            flex: 2,
            child: LayoutBuilder(
              builder: (_, constraints) => _ordersPanel(constraints),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            flex: 1,
            child: _positionsPanel(),
          ),
        ],
      ),
    );
  }

  // ===== 日志 Tab =====
  String? _fmtDate(DateTime? d) {
    if (d == null) return null;
    String two(int x) => x.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)}';
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      firstDate: DateTime(now.year - 3),
      lastDate: DateTime(now.year + 1),
      initialDate: _pickedDate ?? now,
    );
    if (picked != null) setState(() => _pickedDate = picked);
  }

  Future<void> _doQueryLogs() async {
    final eng = _s?.engineId.trim() ?? '';
    if (eng.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请先填写 engine id')));
      return;
    }
    setState(() => _querying = true);
    try {
      final date = _fmtDate(_pickedDate);
      final levels = _levels.isEmpty ? null : _levels.toList();
      final include = _kwCtrl.text.trim().isEmpty ? null : _kwCtrl.text.trim();
      final path = _pathCtrl.text.trim().isEmpty ? null : _pathCtrl.text.trim();

      await WsService.I.queryLogs(
        engine: eng,
        date: date,
        level: levels,
        include: include,
        path: path,
        limit: _limit,
      );

      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已发送日志查询')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('查询失败：$e')));
    } finally {
      if (mounted) setState(() => _querying = false);
    }
  }

  Widget _filtersPanel() {
    final controls = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              onPressed: _pickDate,
              icon: const Icon(Icons.date_range),
              label: Text(_fmtDate(_pickedDate) ?? '选择日期（可选）'),
            ),
            Wrap(
              spacing: 6,
              children: ['DEBUG', 'INFO', 'WARNING', 'ERROR'].map((lv) {
                final sel = _levels.contains(lv);
                return FilterChip(
                  label: Text(lv),
                  selected: sel,
                  onSelected: (v) => setState(() {
                    if (v) {
                      _levels.add(lv);
                    } else {
                      _levels.remove(lv);
                    }
                  }),
                );
              }).toList(),
            ),
            SizedBox(
              width: 220,
              child: TextField(
                controller: _kwCtrl,
                decoration: const InputDecoration(
                  labelText: '关键字（可选）',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            SizedBox(
              width: 280,
              child: TextField(
                controller: _pathCtrl,
                decoration: const InputDecoration(
                  labelText: '指定日志路径（可选）',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            SizedBox(
              width: 120,
              child: TextField(
                controller: _limitCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'limit',
                  border: OutlineInputBorder(),
                ),
                onSubmitted: (_) => setState(() {}),
              ),
            ),
            FilledButton.icon(
              onPressed: _querying ? null : _doQueryLogs,
              icon: const Icon(Icons.search),
              label: Text(_querying ? '查询中…' : '查询日志'),
            ),
          ],
        ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            IconButton.filledTonal(
              onPressed: () => setState(() => _filtersOpen = !_filtersOpen),
              icon: Icon(_filtersOpen ? Icons.expand_less : Icons.expand_more),
              tooltip: _filtersOpen ? '收起筛选' : '展开筛选',
            ),
            Text(_filtersOpen ? '筛选条件（展开）' : '筛选条件（收起）'),
          ],
        ),
        AnimatedCrossFade(
          firstChild: const SizedBox.shrink(),
          secondChild: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 240),
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 8),
              child: controls,
            ),
          ),
          crossFadeState:
          _filtersOpen ? CrossFadeState.showSecond : CrossFadeState.showFirst,
          duration: const Duration(milliseconds: 180),
        ),
      ],
    );
  }

  Widget _tabLogs() {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _filtersPanel(),
          const SizedBox(height: 8),
          Expanded(
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                border: Border.all(color: Colors.black12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: _logLines.isEmpty
                  ? const Center(child: Text('（无日志。设置条件后点击“查询日志”）'))
                  : ListView.builder(
                itemCount: _logLines.length,
                itemBuilder: (_, i) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  child: Text(
                    _logLines[i],
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ===== 历史订单 Tab =====
  int get _histCount => _histOrders.length;
  int _histPageCount() => (_histCount + _histPageSize - 1) ~/ _histPageSize;
  int _lastHistPageIndex() => math.max(0, _histPageCount() - 1);

  List<Map<String, dynamic>> _histOnCurrentPage() {
    if (_histCount == 0) return const [];
    final start = _histPage * _histPageSize;
    final end = math.min(start + _histPageSize, _histCount);
    return _histOrders.sublist(start, end);
  }

  Future<void> _doQueryHistory() async {
    final eng = _s?.engineId.trim() ?? '';
    if (eng.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请先填写 engine id')));
      return;
    }
    setState(() => _histQuerying = true);
    try {
      final data = <String, dynamic>{};
      final lim = int.tryParse(_histLimitCtrl.text.trim());
      if (lim != null) data['limit'] = lim;
      final s = _histStartCtrl.text.trim();
      final e = _histEndCtrl.text.trim();
      if (s.isNotEmpty) data['start_date'] = s;
      if (e.isNotEmpty) data['end_date'] = e;

      await WsService.I.sendEngineCommand(
        engine: eng,
        cmd: 'order.query',
        data: data,
      );

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已发送历史订单查询')));
    } catch (err) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('查询失败：$err')));
    } finally {
      if (mounted) setState(() => _histQuerying = false);
    }
  }

  Widget _histFilters() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 220,
            child: TextField(
              controller: _histStartCtrl,
              decoration: const InputDecoration(
                labelText: 'start_date（可空）',
                hintText: 'YYYY-MM-DD HH:mm:ss',
                border: OutlineInputBorder(),
              ),
            ),
          ),
          SizedBox(
            width: 220,
            child: TextField(
              controller: _histEndCtrl,
              decoration: const InputDecoration(
                labelText: 'end_date（可空）',
                hintText: 'YYYY-MM-DD HH:mm:ss',
                border: OutlineInputBorder(),
              ),
            ),
          ),
          SizedBox(
            width: 140,
            child: TextField(
              controller: _histLimitCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'limit（可空）',
                border: OutlineInputBorder(),
              ),
            ),
          ),
          FilledButton.icon(
            onPressed: _histQuerying ? null : _doQueryHistory,
            icon: const Icon(Icons.search),
            label: Text(_histQuerying ? '查询中…' : '查询订单'),
          ),
        ],
      ),
    );
  }

  Widget _histOrdersPanel() {
    final pageOrders = _histOnCurrentPage();

    // 动态列
    final Set<String> colSet = {};
    for (final m in pageOrders) {
      colSet.addAll(m.keys.map((e) => e.toString()));
    }
    final commonOrderCols = <String>[
      'vt_orderid','orderid','vt_symbol','symbol','exchange',
      'direction','offset','type','status',
      'price','volume','traded','avgFillPrice',
      'trigger_price','reference','datetime',
    ];
    final rest = colSet.difference(commonOrderCols.toSet()).toList()..sort();
    final cols = [...commonOrderCols.where(colSet.contains), ...rest];

    String _fmt(dynamic v) {
      if (v == null) return '';
      if (v is num || v is bool) return v.toString();
      if (v is String) return v;
      return jsonEncode(v);
    }

    final dataColumns = cols
        .map((k) => DataColumn(label: Text(k, style: const TextStyle(fontWeight: FontWeight.w600))))
        .toList();

    final dataRows = pageOrders.map((row) {
      return DataRow(
        cells: [
          for (final k in cols)
            DataCell(
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 80),
                child: Text(_fmt(row[k]), maxLines: 2, overflow: TextOverflow.ellipsis),
              ),
            ),
        ],
      );
    }).toList();

    final pageCnt = _histPageCount();
    final start = _histCount == 0 ? 0 : (_histPage * _histPageSize + 1);
    final end = math.min((_histPage + 1) * _histPageSize, _histCount);

    return Expanded(
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.fromLTRB(12, 4, 12, 12),
        decoration: BoxDecoration(
          border: Border.all(color: Colors.black12),
          borderRadius: BorderRadius.circular(8),
        ),
        child: pageOrders.isEmpty
            ? const Center(child: Text('（无历史订单）'))
            : LayoutBuilder(
          builder: (context, cst) => Column(
            children: [
              // 顶部分页条
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
                child: Row(
                  children: [
                    Text('History Orders（$_histCount）', style: const TextStyle(fontWeight: FontWeight.bold)),
                    const Spacer(),
                    Text('$start - $end / $_histCount'),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(Icons.chevron_left),
                      tooltip: '上一页',
                      onPressed: _histPage > 0 ? () => setState(() => _histPage--) : null,
                    ),
                    Text('${_histPage + 1} / ${pageCnt == 0 ? 1 : pageCnt}'),
                    IconButton(
                      icon: const Icon(Icons.chevron_right),
                      tooltip: '下一页',
                      onPressed: (_histPage < math.max(0, pageCnt - 1))
                          ? () => setState(() => _histPage++)
                          : null,
                    ),
                  ],
                ),
              ),
              // 表格
              Expanded(
                child: Scrollbar(
                  controller: _histHCtrl,
                  thumbVisibility: true,
                  notificationPredicate: (n) => n.metrics.axis == Axis.horizontal,
                  child: SingleChildScrollView(
                    controller: _histHCtrl,
                    scrollDirection: Axis.horizontal,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minWidth: cst.maxWidth),
                      child: SingleChildScrollView(
                        child: DataTable(
                          columns: dataColumns,
                          rows: dataRows,
                          dataRowMinHeight: 36,
                          dataRowMaxHeight: 64,
                          headingRowHeight: 40,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tabHistory() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _histFilters(),
        _histOrdersPanel(),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: _buildAppBar(),
      body: Column(
        children: [
          // ⭐ 仅在“实时数据”页显示状态栏（含 epoch/seq）
          if (_tab.index == 0) _statusBar(),
          Expanded(
            child: TabBarView(
              controller: _tab,
              children: [
                _tabRealtime(),
                _tabLogs(),
                _tabHistory(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
