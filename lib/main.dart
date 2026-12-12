import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

void main() => runApp(const AymanCryptoProApp());

class AymanCryptoProApp extends StatelessWidget {
  const AymanCryptoProApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Ayman Crypto Pro',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0B0E11),
        cardColor: const Color(0xFF1A1F26),
        primaryColor: const Color(0xFFFCD535),
      ),
      home: const Directionality(textDirection: TextDirection.rtl, child: ProHome()),
    );
  }
}

enum Exchange { binance, bybit, okx }

extension ExchangeLabel on Exchange {
  String get title => switch (this) {
        Exchange.binance => 'Binance',
        Exchange.bybit => 'Bybit',
        Exchange.okx => 'OKX',
      };
}

class CoinItem {
  final String symbol, name;
  double price, change24h, volume24h, upProb, score;
  String side;
  CoinItem(this.symbol, this.name, this.price, this.change24h, this.volume24h, this.upProb, this.side, this.score);
  bool get isExcluded => const {'USDTUSDT', 'USDCUSDT', 'FDUSDUSDT', 'UUSDT'}.contains(symbol) || change24h.abs() < 0.25;
}

class OpenPos {
  final String id, symbol, name, side, tf;
  final Exchange exchange;
  final double entry, lev, margin, slRoi;
  double targetRoi, peakRoi;
  bool extended;
  OpenPos(this.id, this.exchange, this.symbol, this.name, this.side, this.tf, this.entry, this.lev, this.margin,
      {this.slRoi = -50.0, this.targetRoi = 200.0, this.peakRoi = 0.0, this.extended = false});

  double roi(double cur) => (entry <= 0 || cur <= 0) ? 0.0 : ((side == 'LONG' ? cur - entry : entry - cur) / entry) * lev * 100.0;
}

class ClosedRec {
  final String symbol, side, tf, reason;
  final Exchange exchange;
  final double entry, exit, lev, roiPct, pnlUsdt;
  ClosedRec(this.exchange, this.symbol, this.side, this.tf, this.entry, this.exit, this.lev, this.roiPct, this.pnlUsdt, this.reason);
  bool get isWin => pnlUsdt > 0;
  Map<String, dynamic> toJson() => {
        'ex': exchange.title,
        'sym': symbol,
        'side': side,
        'tf': tf,
        'entry': entry,
        'exit': exit,
        'lev': lev,
        'roi': double.parse(roiPct.toStringAsFixed(2)),
        'pnl': double.parse(pnlUsdt.toStringAsFixed(2)),
        'reason': reason,
      };
}

class ProHome extends StatefulWidget {
  const ProHome({super.key});
  @override
  State<ProHome> createState() => _ProHomeState();
}

class _ProHomeState extends State<ProHome> {
  WebSocket? _socket;
  StreamSubscription? _sub;
  Timer? _timer;
  Exchange selectedEx = Exchange.binance;
  final Map<Exchange, bool> isLive = {Exchange.binance: true, Exchange.bybit: false, Exchange.okx: false};
  bool active = true, showBanner = true, boostRecovery = true;
  String tf = '15m', query = '';
  double adapt = 0.80, lev = 20.0, margin = 10.0, stopPoolUsdt = 0.0;

  final List<CoinItem> coins = [
    CoinItem('BTCUSDT', 'Bitcoin (BTC)', 88500.0, 2.60, 1850000000, 74.0, 'LONG', 90),
    CoinItem('ETHUSDT', 'Ethereum (ETH)', 3120.0, 1.48, 920000000, 68.0, 'LONG', 84),
    CoinItem('SOLUSDT', 'Solana (SOL)', 145.20, -2.15, 640000000, 34.0, 'SHORT', 87),
    CoinItem('BNBUSDT', 'BNB (BNB)', 612.0, 1.64, 410000000, 70.0, 'LONG', 82),
    CoinItem('XRPUSDT', 'XRP (XRP)', 1.42, -1.85, 530000000, 38.0, 'SHORT', 79),
    CoinItem('PEPEUSDT', 'Pepe (PEPE)', 0.0000142, 5.40, 480000000, 78.0, 'LONG', 92),
    CoinItem('USDTUSDT', 'Tether (USDT)', 1.0, 0.02, 5000000000, 50.0, 'LONG', 10),
    CoinItem('USDCUSDT', 'USDC (USDC)', 1.0, 0.01, 2000000000, 50.0, 'LONG', 10),
  ];
  final List<OpenPos> openList = [];
  final List<ClosedRec> history = [];

  @override
  void initState() {
    super.initState();
    _connectSocket();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted || !active) return;
      setState(() {
        for (final c in coins) {
          _calcSignal(c);
        }
        _checkRules();
      });
    });
  }

  Future<void> _connectSocket() async {
    final streams = coins.where((c) => !c.isExcluded).map((c) => '${c.symbol.toLowerCase()}@ticker').join('/');
    final url = 'wss://stream.binance.com:9443/stream?streams=$streams';
    try {
      await _sub?.cancel();
      await _socket?.close();
      final ws = await WebSocket.connect(url);
      if (!mounted) {
        await ws.close();
        return;
      }
      _socket = ws;
      _sub = ws.listen(
        (msg) {
          final decoded = jsonDecode(msg.toString());
          final d = decoded is Map ? decoded['data'] : null;
          if (d is! Map || !mounted) return;
          final sym = d['s']?.toString() ?? '';
          final p = double.tryParse(d['c']?.toString() ?? '') ?? 0.0;
          final ch = double.tryParse(d['P']?.toString() ?? '') ?? 0.0;
          final vol = double.tryParse(d['q']?.toString() ?? '') ?? 0.0;
          if (p <= 0) return;
          setState(() {
            for (final c in coins) {
              if (c.symbol == sym) {
                c.price = p;
                c.change24h = ch;
                if (vol > 0) c.volume24h = vol;
                _calcSignal(c);
              }
            }
            _checkRules();
          });
        },
        onError: (_) => Future.delayed(const Duration(seconds: 4), _connectSocket),
        onDone: () {
          if (mounted) Future.delayed(const Duration(seconds: 4), _connectSocket);
        },
      );
    } catch (_) {
      if (mounted) Future.delayed(const Duration(seconds: 4), _connectSocket);
    }
  }

  void _calcSignal(CoinItem c) {
    if (c.isExcluded) {
      c.upProb = 50.0;
      c.side = 'LONG';
      c.score = 10.0;
      return;
    }
    final tfMult = {'1m': 1.15, '5m': 1.05, '15m': 1.0, '30m': 0.95, '60m': 0.9}[tf] ?? 1.0;
    c.upProb = double.parse((52.0 + (c.change24h * 3.2 * tfMult * adapt)).clamp(15.0, 92.0).toStringAsFixed(1));
    c.side = c.upProb >= 56.0 ? 'LONG' : (c.upProb <= 44.0 ? 'SHORT' : (c.change24h >= 0 ? 'LONG' : 'SHORT'));
    c.score = double.parse(((c.upProb - 50.0).abs() * 2.0 + min(35.0, c.volume24h / 50000000.0)).clamp(15.0, 99.0).toStringAsFixed(1));
  }

  void _checkRules() {
    final closings = <MapEntry<OpenPos, String>>[];
    for (final pos in openList) {
      final cur = coins.firstWhere((c) => c.symbol == pos.symbol, orElse: () => coins.first).price;
      final r = pos.roi(cur);
      if (r > pos.peakRoi) pos.peakRoi = r;
      if (r <= pos.slRoi) {
        closings.add(MapEntry(pos, 'ستوب (-50%)'));
        continue;
      }
      if (boostRecovery && r >= pos.targetRoi * 0.9) {
        final next = (pos.targetRoi * (stopPoolUsdt > 0 ? 1.5 : 1.25)).clamp(200.0, 1000.0);
        if (next > pos.targetRoi) {
          pos.targetRoi = double.parse(next.toStringAsFixed(1));
          pos.extended = true;
        }
      }
      if (pos.extended && pos.peakRoi >= 200.0 && (pos.peakRoi - r) >= 25.0) {
        closings.add(MapEntry(pos, 'ربح مضاعف مؤمّن'));
      }
    }
    for (final e in closings) {
      _close(e.key, e.value);
    }
  }

  List<CoinItem> get bestCoins {
    final l = coins.where((c) => !c.isExcluded && (query.isEmpty || c.symbol.toLowerCase().contains(query.toLowerCase()) || c.name.toLowerCase().contains(query.toLowerCase()))).toList();
    l.sort((a, b) => b.score.compareTo(a.score));
    return l;
  }

  void _open(CoinItem c) {
    final startTarget = stopPoolUsdt > 0 ? 220.0 : 200.0;
    setState(() {
      openList.insert(0, OpenPos('${DateTime.now().microsecondsSinceEpoch}', selectedEx, c.symbol, c.name, c.side, tf, c.price, lev, margin, targetRoi: startTarget));
    });
  }

  void _close(OpenPos pos, String reason) {
    final exitP = coins.firstWhere((c) => c.symbol == pos.symbol, orElse: () => coins.first).price;
    double r = pos.roi(exitP);
    if (reason.contains('ستوب')) r = max(r, pos.slRoi);
    final pnl = (r / 100.0) * pos.margin;
    setState(() {
      openList.removeWhere((p) => p.id == pos.id);
      history.insert(0, ClosedRec(pos.exchange, pos.symbol, pos.side, pos.tf, pos.entry, exitP, pos.lev, r, pnl, reason));
      if (pnl < 0) stopPoolUsdt += pnl.abs();
      else if (pnl > 0 && stopPoolUsdt > 0) stopPoolUsdt = max(0.0, stopPoolUsdt - pnl);
    });
  }

  Future<void> _copyLog() async {
    await Clipboard.setData(ClipboardData(text: jsonEncode({
      'app': 'Ayman Crypto Pro',
      'exchange': selectedEx.title,
      'stop_pool_usdt': double.parse(stopPoolUsdt.toStringAsFixed(2)),
      'trades': history.take(100).map((e) => e.toJson()).toList(),
    })));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم نسخ السجل.. الصقه هنا لتحليل الاستراتيجية')));
  }

  @override
  void dispose() {
    _sub?.cancel();
    _socket?.close();
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final list = bestCoins;
    final top = list.isNotEmpty ? list.first : null;
    final wins = history.where((e) => e.isWin).length;
    final losses = history.length - wins;
    final acc = history.isEmpty ? 0.0 : (wins / history.length) * 100.0;

    return DefaultTabController(
      length: 5,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: const Color(0xFF14181F),
          title: const Text('Ayman Crypto Pro ⚡', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          actions: [
            DropdownButton<Exchange>(
              value: selectedEx,
              dropdownColor: const Color(0xFF1E2329),
              underline: const SizedBox.shrink(),
              items: Exchange.values.map((e) => DropdownMenuItem(value: e, child: Text(e.title, style: const TextStyle(fontSize: 12)))).toList(),
              onChanged: (e) { if (e != null) setState(() => selectedEx = e); },
            ),
            Switch(value: active, activeColor: Colors.greenAccent, onChanged: (v) => setState(() => active = v)),
          ],
          bottom: const TabBar(
            isScrollable: true,
            indicatorColor: Color(0xFFFCD535),
            labelColor: Color(0xFFFCD535),
            tabs: [Tab(text: 'سكالبينج سريع'), Tab(text: 'صفقاتي النشطة'), Tab(text: 'السجل والدقة'), Tab(text: 'البحث العميق'), Tab(text: 'التكيف')],
          ),
        ),
        body: Column(
          children: [
            if (showBanner && top != null)
              Dismissible(
                key: const ValueKey('banner_pro'),
                onDismissed: (_) => setState(() => showBanner = false),
                child: Container(
                  color: Colors.green[900],
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(children: [
                    Expanded(child: Text('فرصة: ${top.symbol} (${top.side}) • صعود ${top.upProb}% | تعويض: ${stopPoolUsdt.toStringAsFixed(1)}\$', style: const TextStyle(fontSize: 12))),
                    ElevatedButton(style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFCD535)), onPressed: () => _open(top), child: const Text('دخول مكثف', style: TextStyle(color: Colors.black, fontSize: 11))),
                  ]),
                ),
              ),
            Expanded(
              child: TabBarView(children: [
                Column(children: [
                  Wrap(spacing: 6, children: ['1m', '5m', '15m', '30m', '60m'].map((x) => ChoiceChip(
                    label: Text(x), selected: tf == x, selectedColor: const Color(0xFFFCD535),
                    onSelected: (_) => setState(() { tf = x; for (final c in coins) { _calcSignal(c); } }),
                  )).toList()),
                  Expanded(child: ListView.builder(itemCount: list.length, itemBuilder: (_, i) {
                    final c = list[i]; final up = c.upProb >= 55.0;
                    return Card(
                      color: up ? const Color(0xFF16241E) : const Color(0xFF1A1F26),
                      child: ListTile(
                        title: Row(children: [
                          Text(c.name, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(color: (up ? Colors.greenAccent : Colors.orangeAccent).withOpacity(0.18), borderRadius: BorderRadius.circular(5)),
                            child: Text('صعود ${c.upProb}%', style: TextStyle(color: up ? Colors.greenAccent : Colors.orangeAccent, fontSize: 11, fontWeight: FontWeight.bold)),
                          ),
                        ]),
                        subtitle: Text('\$${c.price} | ${c.side} | فرصة ${c.score}%', style: const TextStyle(fontSize: 11)),
                        trailing: ElevatedButton(style: ElevatedButton.styleFrom(backgroundColor: c.side == 'LONG' ? Colors.green[700] : Colors.red[700]), onPressed: () => _open(c), child: Text('${c.side} $tf', style: const TextStyle(fontSize: 11, color: Colors.white))),
                      ),
                    );
                  })),
                ]),
                ListView.builder(itemCount: openList.length, itemBuilder: (_, i) {
                  final p = openList[i];
                  final cur = coins.firstWhere((c) => c.symbol == p.symbol, orElse: () => coins.first).price;
                  final r = p.roi(cur);
                  return Card(child: ListTile(
                    title: Text('${p.symbol} • ${p.side} (${p.lev.toInt()}x)'),
                    subtitle: Text('دخول ${p.entry} | هدف +${p.targetRoi.toInt()}% | ستوب -50%${p.extended ? " ⚡مضاعف" : ""}', style: const TextStyle(fontSize: 11)),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      Text('${r >= 0 ? "+" : ""}${r.toStringAsFixed(1)}%', style: TextStyle(color: r >= 0 ? Colors.greenAccent : Colors.redAccent, fontWeight: FontWeight.bold)),
                      IconButton(icon: const Icon(Icons.close, color: Colors.redAccent), onPressed: () => _close(p, 'إغلاق يدوي')),
                    ]),
                  ));
                }),
                Column(children: [
                  Padding(padding: const EdgeInsets.all(8), child: Text('إجمالي: ${history.length} | رابحة: $wins | خاسرة: $losses | دقة: ${acc.toStringAsFixed(1)}%')),
                  Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: OutlinedButton.icon(icon: const Icon(Icons.copy), label: const Text('نسخ السجل لإرساله هنا'), onPressed: _copyLog)),
                  Expanded(child: ListView.builder(itemCount: history.length, itemBuilder: (_, i) {
                    final h = history[i];
                    return ListTile(
                      title: Text('${h.symbol} • ${h.side} (${h.reason})'),
                      subtitle: Text('دخول ${h.entry} -> إغلاق ${h.exit}', style: const TextStyle(fontSize: 11)),
                      trailing: Text('${h.roiPct >= 0 ? "+" : ""}${h.roiPct.toStringAsFixed(1)}%', style: TextStyle(color: h.isWin ? Colors.greenAccent : Colors.redAccent, fontWeight: FontWeight.bold)),
                    );
                  })),
                ]),
                Padding(padding: const EdgeInsets.all(10), child: TextField(decoration: const InputDecoration(hintText: 'ابحث عن عملة (BTC, SOL, PEPE)...'), onChanged: (v) => setState(() => query = v))),
                Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SwitchListTile(value: boostRecovery, title: const Text('مضاعفة الربح عند استمرار الاتجاه لتعويض الستوب'), onChanged: (v) => setState(() => boostRecovery = v)),
                  Text('معامل التكيف: ${adapt.toStringAsFixed(2)}x'),
                  Slider(value: adapt, min: 0.4, max: 1.5, onChanged: (v) => setState(() { adapt = double.parse(v.toStringAsFixed(2)); for (final c in coins) { _calcSignal(c); } })),
                  Text('الرافعة: ${lev.toInt()}x'),
                  Slider(value: lev, min: 5, max: 100, onChanged: (v) => setState(() => lev = v)),
                  SwitchListTile(value: isLive[selectedEx] ?? true, title: Text('حساب ${selectedEx.title}: ${(isLive[selectedEx] ?? true) ? "LIVE" : "TESTNET"}'), onChanged: (v) => setState(() => isLive[selectedEx] = v)),
                ])),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}
