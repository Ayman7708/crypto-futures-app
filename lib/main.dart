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
        cardColor: const Color(0xFF171C24),
        primaryColor: const Color(0xFFFCD535),
      ),
      home: const Directionality(textDirection: TextDirection.rtl, child: ProTerminalScreen()),
    );
  }
}

enum Exchange { binance, bybit, okx }

extension ExchangeExt on Exchange {
  String get title => switch (this) {
        Exchange.binance => 'Binance',
        Exchange.bybit => 'Bybit',
        Exchange.okx => 'OKX',
      };
}

String formatPrice(double p) {
  if (p <= 0) return '0.00';
  if (p >= 1000) return p.toStringAsFixed(2);
  if (p >= 10) return p.toStringAsFixed(3);
  if (p >= 1) return p.toStringAsFixed(4);
  if (p >= 0.01) return p.toStringAsFixed(6);
  return p.toStringAsFixed(8);
}

class MarketCoin {
  final String symbol;
  final String name;
  final String okxInstId;
  double price;
  final Map<Exchange, double> exPrices;
  double change24h;
  double volume24h;
  double rsi;
  double aiSuccessPct;
  double upwardProb;
  String side;
  double score;
  DateTime lastNetworkTick;

  MarketCoin({
    required this.symbol,
    required this.name,
    required this.okxInstId,
    required this.price,
    required this.change24h,
    required this.volume24h,
    required this.rsi,
    required this.aiSuccessPct,
    required this.upwardProb,
    required this.side,
    required this.score,
    DateTime? lastNetworkTick,
  })  : lastNetworkTick = lastNetworkTick ?? DateTime.fromMillisecondsSinceEpoch(0),
        exPrices = {
          Exchange.binance: price,
          Exchange.bybit: price,
          Exchange.okx: price,
        };

  double priceOf(Exchange ex) => exPrices[ex] ?? price;

  void setPriceOf(Exchange ex, double val) {
    if (val <= 0) return;
    exPrices[ex] = val;
    price = val;
  }

  bool get isStableOrDead =>
      const {'USDTUSDT', 'USDCUSDT', 'FDUSDUSDT', 'DAIUSDT', 'USDEUSDT', 'PYUSDUSDT', 'USDGUSDT', 'USYCUSDT', 'UUSDT'}.contains(symbol) ||
      change24h.abs() < 0.15;
}

class ActivePosition {
  final String id;
  final Exchange exchange;
  final String symbol;
  final String name;
  final String side;
  final String tf;
  final double entryPrice;
  final double leverage;
  final double marginUsdt;
  final double slRoi;
  double targetRoi;
  double peakRoi;
  bool extended;
  final bool isAutoOpened;
  final DateTime openedAt;

  ActivePosition({
    required this.id,
    required this.exchange,
    required this.symbol,
    required this.name,
    required this.side,
    required this.tf,
    required this.entryPrice,
    required this.leverage,
    required this.marginUsdt,
    this.slRoi = -50.0,
    this.targetRoi = 200.0,
    this.peakRoi = 0.0,
    this.extended = false,
    this.isAutoOpened = false,
    required this.openedAt,
  });

  double roi(double cur) {
    if (entryPrice <= 0 || cur <= 0) return 0.0;
    final raw = side == 'LONG' ? (cur - entryPrice) / entryPrice : (entryPrice - cur) / entryPrice;
    return raw * leverage * 100.0;
  }

  double pnl(double cur) => (roi(cur) / 100.0) * marginUsdt;

  double progressToTarget(double cur) {
    final r = roi(cur);
    if (r <= 0 || targetRoi <= 0) return 0.0;
    return ((r / targetRoi) * 100.0).clamp(0.0, 150.0);
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'exchange': exchange.name,
        'symbol': symbol,
        'name': name,
        'side': side,
        'tf': tf,
        'entryPrice': entryPrice,
        'leverage': leverage,
        'marginUsdt': marginUsdt,
        'slRoi': slRoi,
        'targetRoi': targetRoi,
        'peakRoi': peakRoi,
        'extended': extended,
        'isAutoOpened': isAutoOpened,
        'openedAt': openedAt.toIso8601String(),
      };

  factory ActivePosition.fromJson(Map<String, dynamic> j) {
    final exName = j['exchange']?.toString() ?? 'binance';
    final ex = Exchange.values.firstWhere((e) => e.name == exName, orElse: () => Exchange.binance);
    return ActivePosition(
      id: j['id']?.toString() ?? '${DateTime.now().microsecondsSinceEpoch}',
      exchange: ex,
      symbol: j['symbol']?.toString() ?? 'BTCUSDT',
      name: j['name']?.toString() ?? 'Bitcoin (BTC)',
      side: j['side']?.toString() ?? 'LONG',
      tf: j['tf']?.toString() ?? '15m',
      entryPrice: (j['entryPrice'] as num?)?.toDouble() ?? 0.0,
      leverage: (j['leverage'] as num?)?.toDouble() ?? 20.0,
      marginUsdt: (j['marginUsdt'] as num?)?.toDouble() ?? 10.0,
      slRoi: (j['slRoi'] as num?)?.toDouble() ?? -50.0,
      targetRoi: (j['targetRoi'] as num?)?.toDouble() ?? 200.0,
      peakRoi: (j['peakRoi'] as num?)?.toDouble() ?? 0.0,
      extended: j['extended'] == true,
      isAutoOpened: j['isAutoOpened'] == true,
      openedAt: DateTime.tryParse(j['openedAt']?.toString() ?? '') ?? DateTime.now(),
    );
  }
}

class ClosedTradeLog {
  final String symbol;
  final String name;
  final Exchange exchange;
  final String side;
  final String tf;
  final double entryPrice;
  final double exitPrice;
  final double leverage;
  final double marginUsdt;
  final double roiPct;
  final double pnlUsdt;
  final String reason;
  final String lesson;
  final DateTime closedAt;

  ClosedTradeLog({
    required this.symbol,
    required this.name,
    required this.exchange,
    required this.side,
    required this.tf,
    required this.entryPrice,
    required this.exitPrice,
    required this.leverage,
    required this.marginUsdt,
    required this.roiPct,
    required this.pnlUsdt,
    required this.reason,
    required this.lesson,
    required this.closedAt,
  });

  bool get isWin => pnlUsdt > 0;

  Map<String, dynamic> toJson() => {
        'exchange': exchange.title,
        'exchangeKey': exchange.name,
        'symbol': symbol,
        'name': name,
        'side': side,
        'tf': tf,
        'entryPrice': entryPrice,
        'exitPrice': exitPrice,
        'leverage': leverage,
        'marginUsdt': marginUsdt,
        'roiPct': double.parse(roiPct.toStringAsFixed(2)),
        'pnlUsdt': double.parse(pnlUsdt.toStringAsFixed(2)),
        'reason': reason,
        'lesson': lesson,
        'closedAt': closedAt.toIso8601String(),
      };

  factory ClosedTradeLog.fromJson(Map<String, dynamic> j) {
    final exKey = j['exchangeKey']?.toString() ?? j['exchange']?.toString().toLowerCase() ?? 'binance';
    final ex = Exchange.values.firstWhere((e) => e.name == exKey, orElse: () => Exchange.binance);
    return ClosedTradeLog(
      symbol: j['symbol']?.toString() ?? 'BTCUSDT',
      name: j['name']?.toString() ?? (j['symbol']?.toString() ?? 'BTCUSDT'),
      exchange: ex,
      side: j['side']?.toString() ?? 'LONG',
      tf: j['tf']?.toString() ?? '15m',
      entryPrice: (j['entryPrice'] ?? j['entry'] as num?)?.toDouble() ?? 0.0,
      exitPrice: (j['exitPrice'] ?? j['exit'] as num?)?.toDouble() ?? 0.0,
      leverage: (j['leverage'] ?? j['lev'] as num?)?.toDouble() ?? 20.0,
      marginUsdt: (j['marginUsdt'] ?? j['margin'] as num?)?.toDouble() ?? 10.0,
      roiPct: (j['roiPct'] ?? j['roi_pct'] as num?)?.toDouble() ?? 0.0,
      pnlUsdt: (j['pnlUsdt'] ?? j['pnl_usdt'] as num?)?.toDouble() ?? 0.0,
      reason: j['reason']?.toString() ?? '',
      lesson: j['lesson']?.toString() ?? '',
      closedAt: DateTime.tryParse(j['closedAt'] ?? j['closed_at']?.toString() ?? '') ?? DateTime.now(),
    );
  }
}

class ProTerminalScreen extends StatefulWidget {
  const ProTerminalScreen({super.key});

  @override
  State<ProTerminalScreen> createState() => _ProTerminalScreenState();
}

class _ProTerminalScreenState extends State<ProTerminalScreen> with WidgetsBindingObserver {
  static const MethodChannel _bgChannel = MethodChannel('ayman7708/bg_engine');
  final Random _rng = Random();

  WebSocket? _ws;
  StreamSubscription? _wsSub;
  Timer? _marketSyncTimer;
  Timer? _tickTimer;
  DateTime? _lastAutoOpenAt;
  bool hasNetworkFeed = false;

  Exchange selectedEx = Exchange.binance;
  final Map<Exchange, bool> isLiveAccount = {
    Exchange.binance: true,
    Exchange.bybit: true,
    Exchange.okx: true,
  };

  bool botRunning = true;
  bool autoTradeEnabled = true;
  bool autoManageSlTp = true;
  bool selfLearningEnabled = true;
  bool trendProfitBoost = true;
  bool alertDismissed = false;

  String timeframe = '15m';
  final List<String> timeframes = ['1m', '5m', '15m', '30m', '60m'];
  String searchQuery = '';

  double capitalUsdt = 50.0;
  double marginPerTrade = 10.0;
  double leverage = 20.0;
  double adaptFactor = 0.85;
  double stopRecoveryPool = 0.0;
  int maxAutoPositions = 6;

  final List<String> learningNotes = [
    'تهيئة محرك التعلم الذكي برأس مال 50.00\$: حد الستوب -50%، الهدف الأساسي +200% يتضاعف مع استمرار الاتجاه لتعويض الستوب.',
  ];

  final List<MarketCoin> coins = [
    MarketCoin(symbol: 'BTCUSDT', name: 'Bitcoin (BTC)', okxInstId: 'BTC-USDT-SWAP', price: 88500.0, change24h: 2.60, volume24h: 1950000000, rsi: 61.2, aiSuccessPct: 84.0, upwardProb: 75.0, side: 'LONG', score: 93.0),
    MarketCoin(symbol: 'ETHUSDT', name: 'Ethereum (ETH)', okxInstId: 'ETH-USDT-SWAP', price: 3120.0, change24h: 1.65, volume24h: 980000000, rsi: 58.4, aiSuccessPct: 79.0, upwardProb: 69.0, side: 'LONG', score: 87.5),
    MarketCoin(symbol: 'SOLUSDT', name: 'Solana (SOL)', okxInstId: 'SOL-USDT-SWAP', price: 145.20, -2.40, volume24h: 690000000, rsi: 38.5, aiSuccessPct: 81.5, upwardProb: 31.0, side: 'SHORT', score: 90.0),
    MarketCoin(symbol: 'BNBUSDT', name: 'BNB (BNB)', okxInstId: 'BNB-USDT-SWAP', price: 612.0, 1.75, volume24h: 430000000, rsi: 57.9, aiSuccessPct: 77.5, upwardProb: 68.5, side: 'LONG', score: 85.0),
    MarketCoin(symbol: 'XRPUSDT', name: 'XRP (XRP)', okxInstId: 'XRP-USDT-SWAP', price: 1.42, -1.95, volume24h: 550000000, rsi: 40.1, aiSuccessPct: 76.5, upwardProb: 36.0, side: 'SHORT', score: 82.5),
    MarketCoin(symbol: 'PEPEUSDT', name: 'Pepe (PEPE)', okxInstId: 'PEPE-USDT-SWAP', price: 0.0000142, 5.80, volume24h: 510000000, rsi: 66.8, aiSuccessPct: 86.0, upwardProb: 80.0, side: 'LONG', score: 95.0),
    MarketCoin(symbol: 'DOGEUSDT', name: 'Dogecoin (DOGE)', okxInstId: 'DOGE-USDT-SWAP', price: 0.245, 3.20, volume24h: 470000000, rsi: 62.5, aiSuccessPct: 80.5, upwardProb: 73.0, side: 'LONG', score: 88.0),
    MarketCoin(symbol: 'SUIUSDT', name: 'Sui (SUI)', okxInstId: 'SUI-USDT-SWAP', price: 3.45, 4.35, volume24h: 360000000, rsi: 64.0, aiSuccessPct: 83.0, upwardProb: 76.5, side: 'LONG', score: 91.5),
    MarketCoin(symbol: 'UNIUSDT', name: 'Uniswap (UNI)', okxInstId: 'UNI-USDT-SWAP', price: 9.80, 2.15, volume24h: 210000000, rsi: 59.1, aiSuccessPct: 78.0, upwardProb: 68.0, side: 'LONG', score: 84.5),
    MarketCoin(symbol: 'LDOUSDT', name: 'Lido DAO (LDO)', okxInstId: 'LDO-USDT-SWAP', price: 1.54, -1.80, volume24h: 165000000, rsi: 41.2, aiSuccessPct: 75.5, upwardProb: 38.0, side: 'SHORT', score: 80.0),
    MarketCoin(symbol: 'GRTUSDT', name: 'The Graph (GRT)', okxInstId: 'GRT-USDT-SWAP', price: 0.215, 2.50, volume24h: 145000000, rsi: 58.7, aiSuccessPct: 77.0, upwardProb: 67.5, side: 'LONG', score: 82.0),
    MarketCoin(symbol: 'KAIAUSDT', name: 'Kaia (KAIA)', okxInstId: 'KAIA-USDT-SWAP', price: 0.168, 3.40, volume24h: 155000000, rsi: 61.8, aiSuccessPct: 79.5, upwardProb: 71.0, side: 'LONG', score: 85.5),
    MarketCoin(symbol: 'SOSOUSDT', name: 'SoSoValue (SOSO)', okxInstId: 'SOSO-USDT-SWAP', price: 0.68, 4.90, volume24h: 130000000, rsi: 63.4, aiSuccessPct: 81.0, upwardProb: 74.0, side: 'LONG', score: 87.0),
    MarketCoin(symbol: 'ZROUSDT', name: 'LayerZero (ZRO)', okxInstId: 'ZRO-USDT-SWAP', price: 3.92, 2.85, volume24h: 190000000, rsi: 59.8, aiSuccessPct: 78.5, upwardProb: 69.5, side: 'LONG', score: 84.0),
    MarketCoin(symbol: 'AEROUSDT', name: 'Aerodrome (AERO)', okxInstId: 'AERO-USDT-SWAP', price: 1.18, 3.65, volume24h: 140000000, rsi: 62.0, aiSuccessPct: 80.0, upwardProb: 72.0, side: 'LONG', score: 86.0),
    MarketCoin(symbol: 'SENTUSDT', name: 'Sentient (SENT)', okxInstId: 'SENT-USDT-SWAP', price: 0.048, 2.70, volume24h: 120000000, rsi: 57.5, aiSuccessPct: 76.0, upwardProb: 66.5, side: 'LONG', score: 81.0),
    MarketCoin(symbol: 'ZBCNUSDT', name: 'Zebec (ZBCN)', okxInstId: 'ZBCN-USDT-SWAP', price: 0.0024, 1.95, volume24h: 110000000, rsi: 56.2, aiSuccessPct: 75.0, upwardProb: 64.5, side: 'LONG', score: 79.5),
    MarketCoin(symbol: 'JASMYUSDT', name: 'JasmyCoin (JASMY)', okxInstId: 'JASMY-USDT-SWAP', price: 0.0245, -2.20, volume24h: 175000000, rsi: 39.4, aiSuccessPct: 77.0, upwardProb: 35.5, side: 'SHORT', score: 81.5),
    MarketCoin(symbol: 'NEARUSDT', name: 'Near (NEAR)', okxInstId: 'NEAR-USDT-SWAP', price: 5.15, 2.80, volume24h: 240000000, rsi: 60.4, aiSuccessPct: 78.5, upwardProb: 70.0, side: 'LONG', score: 85.0),
    MarketCoin(symbol: 'APTUSDT', name: 'Aptos (APT)', okxInstId: 'APT-USDT-SWAP', price: 9.85, 2.05, volume24h: 205000000, rsi: 57.8, aiSuccessPct: 76.5, upwardProb: 66.0, side: 'LONG', score: 82.0),
    MarketCoin(symbol: 'ARBUSDT', name: 'Arbitrum (ARB)', okxInstId: 'ARB-USDT-SWAP', price: 0.92, -1.55, volume24h: 185000000, rsi: 42.0, aiSuccessPct: 75.0, upwardProb: 39.0, side: 'SHORT', score: 79.0),
    MarketCoin(symbol: 'LINKUSDT', name: 'Chainlink (LINK)', okxInstId: 'LINK-USDT-SWAP', price: 18.90, 2.10, volume24h: 250000000, rsi: 58.9, aiSuccessPct: 77.5, upwardProb: 67.5, side: 'LONG', score: 83.5),
    MarketCoin(symbol: 'AVAXUSDT', name: 'Avalanche (AVAX)', okxInstId: 'AVAX-USDT-SWAP', price: 28.40, -1.70, volume24h: 225000000, rsi: 41.5, aiSuccessPct: 75.5, upwardProb: 38.5, side: 'SHORT', score: 80.5),
    MarketCoin(symbol: 'ADAUSDT', name: 'Cardano (ADA)', okxInstId: 'ADA-USDT-SWAP', price: 0.78, -1.35, volume24h: 215000000, rsi: 43.2, aiSuccessPct: 74.0, upwardProb: 41.0, side: 'SHORT', score: 78.0),
    MarketCoin(symbol: 'LTCUSDT', name: 'Litecoin (LTC)', okxInstId: 'LTC-USDT-SWAP', price: 96.40, 1.45, volume24h: 265000000, rsi: 56.7, aiSuccessPct: 76.0, upwardProb: 65.0, side: 'LONG', score: 82.5),
    MarketCoin(symbol: 'AAVEUSDT', name: 'Aave (AAVE)', okxInstId: 'AAVE-USDT-SWAP', price: 178.0, -1.85, volume24h: 180000000, rsi: 40.8, aiSuccessPct: 75.5, upwardProb: 37.5, side: 'SHORT', score: 80.0),
  ];

  final List<ActivePosition> positions = [];
  final List<ClosedTradeLog> closedTrades = [];

  Future<void> _startAndroidBackgroundService() async {
    if (!Platform.isAndroid) return;
    try {
      await _bgChannel.invokeMethod('startBg');
    } catch (_) {}
  }

  Future<File> _stateFile() async {
    return File('${Directory.systemTemp.path}/ayman_crypto_pro_state.json');
  }

  Future<void> _persistState() async {
    try {
      final file = await _stateFile();
      final payload = {
        'savedAt': DateTime.now().toIso8601String(),
        'selectedEx': selectedEx.name,
        'liveAccounts': {
          Exchange.binance.name: isLiveAccount[Exchange.binance] ?? true,
          Exchange.bybit.name: isLiveAccount[Exchange.bybit] ?? true,
          Exchange.okx.name: isLiveAccount[Exchange.okx] ?? true,
        },
        'botRunning': botRunning,
        'autoTradeEnabled': autoTradeEnabled,
        'autoManageSlTp': autoManageSlTp,
        'selfLearningEnabled': selfLearningEnabled,
        'trendProfitBoost': trendProfitBoost,
        'timeframe': timeframe,
        'capitalUsdt': capitalUsdt,
        'marginPerTrade': marginPerTrade,
        'leverage': leverage,
        'adaptFactor': adaptFactor,
        'stopRecoveryPool': stopRecoveryPool,
        'positions': positions.map((p) => p.toJson()).toList(),
        'closedTrades': closedTrades.take(250).map((c) => c.toJson()).toList(),
        'learningNotes': learningNotes.take(200).toList(),
      };
      await file.writeAsString(jsonEncode(payload), flush: true);
    } catch (_) {}
  }

  Future<void> _restoreSavedState() async {
    try {
      final file = await _stateFile();
      if (!await file.exists()) return;
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is! Map || !mounted) return;

      setState(() {
        final exStr = decoded['selectedEx']?.toString();
        if (exStr != null) {
          selectedEx = Exchange.values.firstWhere((e) => e.name == exStr, orElse: () => Exchange.binance);
        }
        final liveMap = decoded['liveAccounts'];
        if (liveMap is Map) {
          for (final ex in Exchange.values) {
            if (liveMap[ex.name] is bool) isLiveAccount[ex] = liveMap[ex.name] as bool;
          }
        }
        if (decoded['botRunning'] is bool) botRunning = decoded['botRunning'] as bool;
        if (decoded['autoTradeEnabled'] is bool) autoTradeEnabled = decoded['autoTradeEnabled'] as bool;
        if (decoded['autoManageSlTp'] is bool) autoManageSlTp = decoded['autoManageSlTp'] as bool;
        if (decoded['selfLearningEnabled'] is bool) selfLearningEnabled = decoded['selfLearningEnabled'] as bool;
        if (decoded['trendProfitBoost'] is bool) trendProfitBoost = decoded['trendProfitBoost'] as bool;
        if (decoded['timeframe'] is String && timeframes.contains(decoded['timeframe'])) {
          timeframe = decoded['timeframe'] as String;
        }
        capitalUsdt = (decoded['capitalUsdt'] as num?)?.toDouble() ?? capitalUsdt;
        marginPerTrade = (decoded['marginPerTrade'] as num?)?.toDouble() ?? marginPerTrade;
        leverage = (decoded['leverage'] as num?)?.toDouble() ?? leverage;
        adaptFactor = (decoded['adaptFactor'] as num?)?.toDouble() ?? adaptFactor;
        stopRecoveryPool = (decoded['stopRecoveryPool'] as num?)?.toDouble() ?? stopRecoveryPool;

        final posList = decoded['positions'];
        if (posList is List) {
          positions
            ..clear()
            ..addAll(posList.whereType().map((m) => ActivePosition.fromJson(Map<String, dynamic>.from(m))));
        }
        final histList = decoded['closedTrades'];
        if (histList is List) {
          closedTrades
            ..clear()
            ..addAll(histList.whereType().map((m) => ClosedTradeLog.fromJson(Map<String, dynamic>.from(m))));
        }
        final notesList = decoded['learningNotes'];
        if (notesList is List && notesList.isNotEmpty) {
          learningNotes
            ..clear()
            ..addAll(notesList.map((e) => e.toString()));
        }

        for (final c in coins) {
          _computeCoinMetrics(c);
        }
      });
    } catch (_) {}
  }

  /// دورة تشغيل متكاملة: تحديث الأسعار/الحركة، متابعة الستوب والأهداف، ثم البحث والفتح التلقائي
  void _runAutonomousCycle() {
    if (!botRunning) return;
    final now = DateTime.now();
    final offlineMode = !hasNetworkFeed || now.difference(coins.first.lastNetworkTick).inSeconds > 12;

    for (final c in coins) {
      if (c.isStableOrDead || c.price <= 0) continue;
      if (offlineMode) {
        final drift = (c.upwardProb - 50.0) / 50.0;
        final shock = (_rng.nextDouble() - 0.48) * 0.0045 + (drift * 0.0012);
        final nextP = max(0.00000001, c.price * (1.0 + shock));
        c.setPriceOf(Exchange.binance, nextP);
        c.exPrices[Exchange.bybit] = nextP * 1.0002;
        c.exPrices[Exchange.okx] = nextP * 0.9998;
        c.change24h = (c.change24h + shock * 100.0).clamp(-45.0, 65.0);
      }
      _computeCoinMetrics(c);
    }

    if (autoManageSlTp) {
      _checkPositionsRules();
    }
    _runAutoOpenEngine();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _startAndroidBackgroundService();
    _runAutonomousCycle();
    _persistState();
    if (state == AppLifecycleState.resumed && mounted) {
      _restoreSavedState().then((_) {
        _syncLiveMarketsAndExpandCoins().then((_) {
          if (!mounted) return;
          setState(() {
            _runAutonomousCycle();
          });
          _persistState();
        });
      });
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startAndroidBackgroundService();

    for (final c in coins) {
      _computeCoinMetrics(c);
    }

    _restoreSavedState().then((_) {
      if (!mounted) return;
      setState(() {
        _runAutonomousCycle();
      });
      _persistState();
      _syncLiveMarketsAndExpandCoins();
      _connectAllTickersWs();
    });

    _marketSyncTimer = Timer.periodic(const Duration(seconds: 7), (_) {
      if (mounted && botRunning) _syncLiveMarketsAndExpandCoins();
    });

    _tickTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted || !botRunning) return;
      _startAndroidBackgroundService();
      setState(() {
        _runAutonomousCycle();
      });
      _persistState();
    });
  }

  Future<void> _connectAllTickersWs() async {
    const url = 'wss://fstream.binance.com/ws/!ticker@arr';
    try {
      await _wsSub?.cancel();
      await _ws?.close();
      final socket = await WebSocket.connect(url).timeout(const Duration(seconds: 6));
      if (!mounted) {
        await socket.close();
        return;
      }
      _ws = socket;
      _wsSub = socket.listen(
        (raw) {
          final decoded = jsonDecode(raw.toString());
          if (decoded is! List || !mounted) return;
          final liveMap = <String, Map<String, double>>{};
          for (final item in decoded) {
            if (item is! Map) continue;
            final sym = item['s']?.toString() ?? '';
            if (!sym.endsWith('USDT')) continue;
            final p = double.tryParse(item['c']?.toString() ?? '') ?? 0.0;
            final chg = double.tryParse(item['P']?.toString() ?? '') ?? 0.0;
            final vol = double.tryParse(item['q']?.toString() ?? '') ?? 0.0;
            if (p > 0) liveMap[sym] = {'p': p, 'c': chg, 'v': vol};
          }
          if (liveMap.isEmpty) return;

          final now = DateTime.now();
          setState(() {
            hasNetworkFeed = true;
            for (final c in coins) {
              final m = liveMap[c.symbol];
              if (m != null) {
                final lp = m['p']!;
                c.setPriceOf(Exchange.binance, lp);
                c.exPrices[Exchange.bybit] = lp * 1.0002;
                c.exPrices[Exchange.okx] = lp * 0.9998;
                c.change24h = m['c']!;
                if (m['v']! > 0) c.volume24h = m['v']!;
                c.lastNetworkTick = now;
                _computeCoinMetrics(c);
              }
            }
            if (autoManageSlTp) _checkPositionsRules();
            _runAutoOpenEngine();
          });
        },
        onError: (_) {
          if (mounted) setState(() => hasNetworkFeed = false);
          Future.delayed(const Duration(seconds: 4), _connectAllTickersWs);
        },
        onDone: () {
          if (mounted) {
            setState(() => hasNetworkFeed = false);
            Future.delayed(const Duration(seconds: 4), _connectAllTickersWs);
          }
        },
      );
    } catch (_) {
      if (mounted) {
        setState(() => hasNetworkFeed = false);
        Future.delayed(const Duration(seconds: 4), _connectAllTickersWs);
      }
    }
  }

  Future<void> _syncLiveMarketsAndExpandCoins() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final bybitPrices = <String, double>{};
      final okxPrices = <String, double>{};
      bool anySuccess = false;

      final bReq = await client.getUrl(Uri.parse('https://api.bybit.com/v5/market/tickers?category=linear'));
      final bRes = await bReq.close();
      if (bRes.statusCode == 200) {
        anySuccess = true;
        final bBody = await bRes.transform(utf8.decoder).join();
        final bJson = jsonDecode(bBody);
        final bResult = bJson is Map ? bJson['result'] : null;
        final bList = bResult is Map ? bResult['list'] : null;
        if (bList is List) {
          for (final item in bList) {
            if (item is! Map) continue;
            final sym = item['symbol']?.toString() ?? '';
            final lp = double.tryParse(item['lastPrice']?.toString() ?? '') ?? 0.0;
            if (sym.isNotEmpty && lp > 0) bybitPrices[sym] = lp;
          }
        }
      }

      final oReq = await client.getUrl(Uri.parse('https://www.okx.com/api/v5/market/tickers?instType=SWAP'));
      final oRes = await oReq.close();
      if (oRes.statusCode == 200) {
        anySuccess = true;
        final oBody = await oRes.transform(utf8.decoder).join();
        final oJson = jsonDecode(oBody);
        final oData = oJson is Map ? oJson['data'] : null;
        if (oData is List) {
          for (final item in oData) {
            if (item is! Map) continue;
            final inst = item['instId']?.toString() ?? '';
            final lp = double.tryParse(item['last']?.toString() ?? '') ?? 0.0;
            if (inst.isNotEmpty && lp > 0) okxPrices[inst] = lp;
          }
        }
      }

      final fReq = await client.getUrl(Uri.parse('https://fapi.binance.com/fapi/v1/ticker/24hr'));
      final fRes = await fReq.close();
      if (fRes.statusCode == 200) {
        anySuccess = true;
        final fBody = await fRes.transform(utf8.decoder).join();
        final fList = jsonDecode(fBody);
        if (fList is List && mounted) {
          final now = DateTime.now();
          final existingBySym = {for (final c in coins) c.symbol: c};
          final extraCandidates = <MarketCoin>[];

          for (final item in fList) {
            if (item is! Map) continue;
            final sym = item['symbol']?.toString() ?? '';
            if (!sym.endsWith('USDT')) continue;
            final lp = double.tryParse(item['lastPrice']?.toString() ?? '') ?? 0.0;
            final chg = double.tryParse(item['priceChangePercent']?.toString() ?? '') ?? 0.0;
            final vol = double.tryParse(item['quoteVolume']?.toString() ?? '') ?? 0.0;
            if (lp <= 0) continue;

            final found = existingBySym[sym];
            if (found != null) {
              found.setPriceOf(Exchange.binance, lp);
              found.exPrices[Exchange.bybit] = bybitPrices[sym] ?? lp;
              final baseTick = sym.replaceAll('USDT', '');
              final okxKey = '$baseTick-USDT-SWAP';
              found.exPrices[Exchange.okx] = okxPrices[okxKey] ?? lp;
              found.change24h = chg;
              if (vol > 0) found.volume24h = vol;
              found.lastNetworkTick = now;
              _computeCoinMetrics(found);
            } else if (vol >= 15000000 && coins.length + extraCandidates.length < 120) {
              final baseTick = sym.replaceAll('USDT', '');
              final okxKey = '$baseTick-USDT-SWAP';
              final newCoin = MarketCoin(
                symbol: sym,
                name: '$baseTick ($baseTick)',
                okxInstId: okxKey,
                price: lp,
                change24h: chg,
                volume24h: vol,
                rsi: 50.0,
                aiSuccessPct: 70.0,
                upwardProb: 50.0,
                side: chg >= 0 ? 'LONG' : 'SHORT',
                score: 60.0,
                lastNetworkTick: now,
              );
              newCoin.setPriceOf(Exchange.binance, lp);
              newCoin.exPrices[Exchange.bybit] = bybitPrices[sym] ?? lp;
              newCoin.exPrices[Exchange.okx] = okxPrices[okxKey] ?? lp;
              _computeCoinMetrics(newCoin);
              if (!newCoin.isStableOrDead) extraCandidates.add(newCoin);
            }
          }

          setState(() {
            hasNetworkFeed = true;
            for (final c in coins) {
              if (bybitPrices.containsKey(c.symbol)) c.exPrices[Exchange.bybit] = bybitPrices[c.symbol]!;
              if (okxPrices.containsKey(c.okxInstId)) c.exPrices[Exchange.okx] = okxPrices[c.okxInstId]!;
            }
            if (extraCandidates.isNotEmpty) {
              coins.addAll(extraCandidates);
            }
          });
        }
      }

      if (!anySuccess && mounted) {
        setState(() => hasNetworkFeed = false);
      }
    } catch (_) {
      if (mounted) setState(() => hasNetworkFeed = false);
    } finally {
      client.close(force: true);
    }
  }

  void _computeCoinMetrics(MarketCoin c) {
    if (c.isStableOrDead) {
      c.upwardProb = 50.0;
      c.rsi = 50.0;
      c.aiSuccessPct = 50.0;
      c.side = 'LONG';
      c.score = 10.0;
      return;
    }
    final tfWeight = {'1m': 1.18, '5m': 1.08, '15m': 1.00, '30m': 0.94, '60m': 0.88}[timeframe] ?? 1.0;
    final up = (52.0 + (c.change24h * 3.3 * tfWeight * adaptFactor)).clamp(15.0, 94.0);
    c.upwardProb = double.parse(up.toStringAsFixed(1));
    c.rsi = double.parse((50.0 + (c.change24h * 2.4 * tfWeight)).clamp(22.0, 79.0).toStringAsFixed(1));

    if (c.upwardProb >= 55.0) {
      c.side = 'LONG';
    } else if (c.upwardProb <= 45.0) {
      c.side = 'SHORT';
    } else {
      c.side = c.change24h >= 0 ? 'LONG' : 'SHORT';
    }

    final dirStrength = (c.upwardProb - 50.0).abs() * 1.4;
    final volBonus = min(16.0, c.volume24h / 90000000.0);
    final winBonus = (winRate - 50.0) * 0.25;
    c.aiSuccessPct = double.parse((58.0 + dirStrength + volBonus + winBonus).clamp(54.0, 96.5).toStringAsFixed(1));
    c.score = double.parse((c.aiSuccessPct + min(15.0, c.volume24h / 120000000.0)).clamp(20.0, 99.5).toStringAsFixed(1));
  }

  void _runAutoOpenEngine() {
    if (!botRunning || !autoTradeEnabled) return;
    if (positions.length >= maxAutoPositions) return;

    final now = DateTime.now();
    if (_lastAutoOpenAt != null && now.difference(_lastAutoOpenAt!).inSeconds < 8) {
      return;
    }

    final candidates = filteredCoins.where((c) {
      if (c.aiSuccessPct < 78.0) return false;
      final alreadyOpen = positions.any((p) => p.symbol == c.symbol && p.exchange == selectedEx);
      return !alreadyOpen;
    }).toList();

    if (candidates.isEmpty) return;

    final best = candidates.first;
    final useMargin = min(marginPerTrade, capitalUsdt);
    if (useMargin < 1.0) return;

    _lastAutoOpenAt = now;
    _openPosition(best, isAuto: true, silent: true);
  }

  void _checkPositionsRules() {
    final pendingClose = <MapEntry<ActivePosition, String>>[];
    for (final p in positions) {
      final coin = coins.firstWhere((c) => c.symbol == p.symbol, orElse: () => coins.first);
      final cur = coin.priceOf(p.exchange);
      final r = p.roi(cur);
      if (r > p.peakRoi) p.peakRoi = r;

      if (r <= p.slRoi) {
        pendingClose.add(MapEntry(p, 'وقف خسارة (-50%)'));
        continue;
      }

      if (trendProfitBoost && r >= p.targetRoi * 0.9) {
        final mult = stopRecoveryPool > 0 ? 1.5 : 1.25;
        final nextT = (p.targetRoi * mult).clamp(200.0, 12


cd ~/crypto-futures-app && cat << 'EOF' > lib/main.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';

void main() => runApp(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(scaffoldBackgroundColor: const Color(0xFF0B0E11)),
      home: const Directionality(textDirection: TextDirection.rtl, child: BotHome()),
    ));

String fp(double p) => p <= 0 ? '0' : p >= 1000 ? p.toStringAsFixed(2) : p >= 1 ? p.toStringAsFixed(4) : p.toStringAsFixed(7);

class Coin {
  final String sym, name;
  double price, chg, vol, rsi, ai, up;
  String side;
  Coin(this.sym, this.name, this.price, this.chg, this.vol, {this.rsi = 50, this.ai = 75, this.up = 50, this.side = 'LONG'});
  bool get skip => const {'USDTUSDT', 'USDCUSDT', 'FDUSDUSDT', 'DAIUSDT', 'USDEUSDT', 'PYUSDUSDT'}.contains(sym) || chg.abs() < 0.15;
}

class Pos {
  final String id, sym, side, tf;
  final double entry, lev, margin, sl;
  double target, peak;
  bool ext;
  Pos(this.id, this.sym, this.side, this.tf, this.entry, this.lev, this.margin,
      {this.sl = -50, this.target = 200, this.peak = 0, this.ext = false});
  double roi(double cur) => entry <= 0 || cur <= 0 ? 0 : (side == 'LONG' ? (cur - entry) / entry : (entry - cur) / entry) * lev * 100;
  double pnl(double cur) => (roi(cur) / 100) * margin;
  Map<String, dynamic> j() => {'id': id, 'sym': sym, 'side': side, 'tf': tf, 'entry': entry, 'lev': lev, 'margin': margin, 'sl': sl, 'target': target, 'peak': peak, 'ext': ext};
  factory Pos.f(Map m) => Pos('${m['id']}', '${m['sym']}', '${m['side']}', '${m['tf']}', (m['entry'] as num).toDouble(), (m['lev'] as num).toDouble(), (m['margin'] as num).toDouble(),
      sl: (m['sl'] as num?)?.toDouble() ?? -50, target: (m['target'] as num?)?.toDouble() ?? 200, peak: (m['peak'] as num?)?.toDouble() ?? 0, ext: m['ext'] == true);
}

class Hist {
  final String sym, side, reason;
  final double entry, exit, roi, pnl;
  final bool win;
  Hist(this.sym, this.side, this.entry, this.exit, this.roi, this.pnl, this.reason, this.win);
  Map<String, dynamic> j() => {'sym': sym, 'side': side, 'entry': entry, 'exit': exit, 'roi': roi, 'pnl': pnl, 'reason': reason, 'win': win};
  factory Hist.f(Map m) => Hist('${m['sym']}', '${m['side']}', (m['entry'] as num).toDouble(), (m['exit'] as num).toDouble(), (m['roi'] as num).toDouble(), (m['pnl'] as num).toDouble(), '${m['reason']}', m['win'] == true);
}

class BotHome extends StatefulWidget {
  const BotHome({super.key});
  @override
  State<BotHome> createState() => _BotHomeState();
}

class _BotHomeState extends State<BotHome> with WidgetsBindingObserver {
  final rng = Random();
  Timer? t1, t2;
  bool on = true, autoOpen = true, boost = true, online = false;
  String tf = '15m', q = '';
  double cap = 50, margin = 10, lev = 20, adapt = 0.85, recPool = 0;
  DateTime? lastAuto;

  final coins = <Coin>[
    Coin('BTCUSDT', 'Bitcoin', 88500, 2.5, 1e9), Coin('ETHUSDT', 'Ethereum', 3120, 1.7, 7e8),
    Coin('SOLUSDT', 'Solana', 145, -2.2, 5e8), Coin('BNBUSDT', 'BNB', 612, 1.8, 4e8),
    Coin('XRPUSDT', 'XRP', 1.42, -1.9, 4e8), Coin('PEPEUSDT', 'Pepe', 0.000014, 5.6, 4e8),
    Coin('DOGEUSDT', 'Dogecoin', 0.245, 3.1, 3e8), Coin('SUIUSDT', 'Sui', 3.45, 4.2, 3e8),
    Coin('UNIUSDT', 'Uniswap', 9.8, 2.2, 2e8), Coin('LDOUSDT', 'Lido DAO', 1.54, -1.8, 1.5e8),
    Coin('GRTUSDT', 'The Graph', 0.215, 2.4, 1.4e8), Coin('KAIAUSDT', 'Kaia', 0.168, 3.3, 1.5e8),
    Coin('SOSOUSDT', 'SoSoValue', 0.68, 4.7, 1.2e8), Coin('ZROUSDT', 'LayerZero', 3.92, 2.8, 1.8e8),
    Coin('AEROUSDT', 'Aerodrome', 1.18, 3.5, 1.3e8), Coin('SENTUSDT', 'Sentient', 0.048, 2.6, 1.1e8),
    Coin('JASMYUSDT', 'JasmyCoin', 0.0245, -2.1, 1.6e8), Coin('NEARUSDT', 'Near', 5.15, 2.7, 2e8),
    Coin('APTUSDT', 'Aptos', 9.85, 2.0, 1.9e8), Coin('LINKUSDT', 'Chainlink', 18.9, 2.1, 2.2e8),
  ];
  final pos = <Pos>[];
  final hist = <Hist>[];
  final notes = <String>['بدء البوت برأس مال 50\$ | ستوب -50% | هدف 200%+ يتضاعف لتعويض الستوب.'];

  File get _f => File('${Directory.systemTemp.path}/acp_lite.json');

  Future<void> save() async {
    try {
      await _f.writeAsString(jsonEncode({
        'on': on, 'autoOpen': autoOpen, 'boost': boost, 'tf': tf, 'cap': cap, 'margin': margin, 'lev': lev, 'adapt': adapt, 'recPool': recPool,
        'pos': pos.map((e) => e.j()).toList(), 'hist': hist.take(150).map((e) => e.j()).toList(), 'notes': notes.take(100).toList(),
      }), flush: true);
    } catch (_) {}
  }

  Future<void> load() async {
    try {
      if (!await _f.exists()) return;
      final d = jsonDecode(await _f.readAsString());
      if (d is! Map || !mounted) return;
      setState(() {
        on = d['on'] != false; autoOpen = d['autoOpen'] != false; boost = d['boost'] != false;
        tf = '${d['tf'] ?? '15m'}'; cap = (d['cap'] as num?)?.toDouble() ?? 50;
        margin = (d['margin'] as num?)?.toDouble() ?? 10; lev = (d['lev'] as num?)?.toDouble() ?? 20;
        adapt = (d['adapt'] as num?)?.toDouble() ?? 0.85; recPool = (d['recPool'] as num?)?.toDouble() ?? 0;
        if (d['pos'] is List) pos..clear()..addAll((d['pos'] as List).whereType().map((e) => Pos.f(e)));
        if (d['hist'] is List) hist..clear()..addAll((d['hist'] as List).whereType().map((e) => Hist.f(e)));
        if (d['notes'] is List && (d['notes'] as List).isNotEmpty) notes..clear()..addAll((d['notes'] as List).map((e) => '$e'));
      });
    } catch (_) {}
  }

  void calc(Coin c) {
    if (c.skip) { c.up = 50; c.rsi = 50; c.ai = 50; return; }
    final w = {'1m': 1.18, '5m': 1.08, '15m': 1.0, '30m': 0.94, '60m': 0.88}[tf] ?? 1.0;
    c.up = double.parse((52 + c.chg * 3.3 * w * adapt).clamp(15, 94).toStringAsFixed(1));
    c.rsi = double.parse((50 + c.chg * 2.4 * w).clamp(22, 79).toStringAsFixed(1));
    c.side = c.up >= 55 ? 'LONG' : (c.up <= 45 ? 'SHORT' : (c.chg >= 0 ? 'LONG' : 'SHORT'));
    c.ai = double.parse((58 + (c.up - 50).abs() * 1.4 + min(16, c.vol / 9e7)).clamp(54, 96).toStringAsFixed(1));
  }

  Future<void> syncMarket() async {
    final hc = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final req = await hc.getUrl(Uri.parse('https://fapi.binance.com/fapi/v1/ticker/24hr'));
      final res = await req.close();
      if (res.statusCode == 200 && mounted) {
        final arr = jsonDecode(await res.transform(utf8.decoder).join());
        if (arr is List) {
          final map = {for (final c in coins) c.sym: c};
          final extra = <Coin>[];
          for (final it in arr) {
            if (it is! Map) continue;
            final s = '${it['s'] ?? ''}';
            if (!s.endsWith('USDT')) continue;
            final p = double.tryParse('${it['c'] ?? ''}') ?? 0;
            final ch = double.tryParse('${it['P'] ?? ''}') ?? 0;
            final v = double.tryParse('${it['q'] ?? ''}') ?? 0;
            if (p <= 0) continue;
            if (map[s] != null) {
              map[s]!..price = p..chg = ch..vol = v;
              calc(map[s]!);
            } else if (v >= 2e7 && coins.length + extra.length < 100) {
              final nc = Coin(s, s.replaceAll('USDT', ''), p, ch, v);
              calc(nc);
              if (!nc.skip) extra.add(nc);
            }
          }
          setState(() { online = true; coins.addAll(extra); });
        }
      }
    } catch (_) {
      if (mounted) setState(() => online = false);
    } finally {
      hc.close(force: true);
    }
  }

  void openPos(Coin c, {bool auto = false}) {
    final m = min(margin, cap);
    if (m < 1) return;
    setState(() => pos.insert(0, Pos('${DateTime.now().microsecondsSinceEpoch}', c.sym, c.side, tf, c.price, lev, m, target: recPool > 0 ? 220 : 200)));
    if (auto) notes.insert(0, '🤖 فتح تلقائي ${c.sym} (${c.side}) AI ${c.ai}% @ \$${fp(c.price)}');
    save();
  }

  void closePos(Pos p, String reason) {
    final c = coins.firstWhere((e) => e.sym == p.sym, orElse: () => coins.first);
    final exP = c.price;
    double r = p.roi(exP);
    if (reason.contains('-50%')) r = max(r, p.sl);
    final pnl = (r / 100) * p.margin;
    setState(() {
      pos.removeWhere((e) => e.id == p.id);
      cap = max(0, cap + pnl);
      if (pnl > 0) {
        recPool = max(0, recPool - pnl);
        adapt = (adapt + 0.02).clamp(0.4, 1.5);
        notes.insert(0, '✅ ربح ${p.sym} +${pnl.toStringAsFixed(2)}\$ (${r.toStringAsFixed(1)}%) | رأس المال: ${cap.toStringAsFixed(2)}\$');
      } else {
        recPool += pnl.abs();
        adapt = (adapt - 0.03).clamp(0.4, 1.5);
        notes.insert(0, '❌ ستوب ${p.sym} ${pnl.toStringAsFixed(2)}\$ | تعويض: ${recPool.toStringAsFixed(2)}\$');
      }
      hist.insert(0, Hist(p.sym, p.side, p.entry, exP, r, pnl, reason, pnl > 0));
    });
    save();
  }

  void cycle() {
    if (!on || !mounted) return;
    setState(() {
      for (final c in coins) {
        if (c.skip || c.price <= 0) continue;
        if (!online) {
          c.price = max(1e-8, c.price * (1 + (rng.nextDouble() - 0.48) * 0.004 + ((c.up - 50) / 50) * 0.001));
        }
        calc(c);
      }
      final toClose = <MapEntry<Pos, String>>[];
      for (final p in pos) {
        final c = coins.firstWhere((e) => e.sym == p.sym, orElse: () => coins.first);
        final r = p.roi(c.price);
        if (r > p.peak) p.peak = r;
        if (r <= p.sl) { toClose.add(MapEntry(p, 'ستوب (-50%)')); continue; }
        if (boost && r >= p.target * 0.9) { p.target = (p.target * (recPool > 0 ? 1.5 : 1.25)).clamp(200, 1200); p.ext = true; }
        if (p.ext && p.peak >= 200 && p.peak - r >= 25) toClose.add(MapEntry(p, 'ربح مضاعف'));
      }
      for (final e in toClose) closePos(e.key, e.value);

      final now = DateTime.now();
      if (autoOpen && pos.length < 6 && (lastAuto == null || now.difference(lastAuto!).inSeconds >= 8)) {
        final top = coins.where((c) => !c.skip && c.ai >= 78 && !pos.any((p) => p.sym == c.sym)).toList()
          ..sort((a, b) => b.ai.compareTo(a.ai));
        if (top.isNotEmpty && min(margin, cap) >= 1) { lastAuto = now; openPos(top.first, auto: true); }
      }
    });
    save();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    load().then((_) { syncMarket(); cycle(); });
    t1 = Timer.periodic(const Duration(seconds: 7), (_) { if (on) syncMarket(); });
    t2 = Timer.periodic(const Duration(seconds: 3), (_) => cycle());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) { save(); if (s == AppLifecycleState.resumed) load().then((_) { syncMarket(); cycle(); }); }

  @override
  void dispose() { save(); WidgetsBinding.instance.removeObserver(this); t1?.cancel(); t2?.cancel(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final list = coins.where((c) => !c.skip && (q.isEmpty || c.sym.toLowerCase().contains(q.toLowerCase()) || c.name.toLowerCase().contains(q.toLowerCase()))).toList()
      ..sort((a, b) => b.ai.compareTo(a.ai));

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text('Ayman Crypto Pro | ${cap.toStringAsFixed(2)}\$ | ${online ? "LIVE" : "AI"}', style: const TextStyle(fontSize: 13)),
          actions: [
            IconButton(icon: Icon(Icons.smart_toy, color: autoOpen ? Colors.greenAccent : Colors.white38), onPressed: () { setState(() => autoOpen = !autoOpen); save(); }),
            Switch(value: on, activeColor: Colors.greenAccent, onChanged: (v) { setState(() => on = v); save(); }),
          ],
          bottom: TabBar(tabs: [const Tab(text: 'السوق'), Tab(text: 'صفقاتي (${pos.length})'), const Tab(text: 'التعلم والإعداد')]),
        ),
        body: TabBarView(children: [
          Column(children: [
            Padding(padding: const EdgeInsets.all(8), child: TextField(decoration: const InputDecoration(hintText: 'بحث عملة...', isDense: true, border: OutlineInputBorder()), onChanged: (v) => setState(() => q = v))),
            SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: ['1m', '5m', '15m', '30m', '60m'].map((x) => Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: ChoiceChip(label: Text(x), selected: tf == x, onSelected: (_) { setState(() => tf = x); save(); }))).toList())),
            Expanded(child: ListView.builder(itemCount: list.length, itemBuilder: (_, i) {
              final c = list[i];
              return ListTile(
                dense: true,
                leading: ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: c.side == 'LONG' ? Colors.green[700] : Colors.red[700], padding: const EdgeInsets.symmetric(horizontal: 8)),
                  onPressed: () => openPos(c),
                  child: Text('${c.side} $tf', style: const TextStyle(fontSize: 10, color: Colors.white)),
                ),
                title: Text('${c.name} (${c.sym}) • اتجاه ${c.up}%', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                subtitle: Text('\$${fp(c.price)} | 24h: ${c.chg.toStringAsFixed(1)}% | AI: ${c.ai}% | RSI: ${c.rsi}', style: const TextStyle(fontSize: 10.5)),
              );
            })),
          ]),
          ListView(children: [
            ...pos.map((p) {
              final c = coins.firstWhere((e) => e.sym == p.sym, orElse: () => coins.first);
              final r = p.roi(c.price);
              final prog = ((r / p.target) * 100).clamp(0.0, 100.0) / 100;
              return Card(margin: const EdgeInsets.all(6), child: ListTile(
                title: Text('${p.sym} • ${p.side} (${r >= 0 ? "+" : ""}${r.toStringAsFixed(1)}% | ${p.pnl(c.price).toStringAsFixed(2)}\$)', style: TextStyle(fontSize: 12, color: r >= 0 ? Colors.greenAccent : Colors.redAccent)),
                subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('دخول \$${fp(p.entry)} -> وصل \$${fp(c.price)} | هدف +${p.target.toStringAsFixed(0)}%${p.ext ? " ⚡" : ""} | ستوب -50%', style: const TextStyle(fontSize: 10.5)),
                  const SizedBox(height: 4),
                  LinearProgressIndicator(value: prog, color: r >= 0 ? Colors.greenAccent : Colors.redAccent),
                ]),
                trailing: IconButton(icon: const Icon(Icons.close, color: Colors.redAccent), onPressed: () => closePos(p, 'يدوي')),
              ));
            }),
            ...hist.map((h) => ListTile(dense: true, title: Text('${h.sym} ${h.side} (${h.reason}) • ${h.pnl.toStringAsFixed(2)}\$'), subtitle: Text('دخول \$${fp(h.entry)} -> خروج \$${fp(h.exit)} (${h.roi.toStringAsFixed(1)}%)'))),
          ]),
          ListView(padding: const EdgeInsets.all(10), children: [
            SwitchListTile(title: const Text('فتح تلقائي للصفقات'), value: autoOpen, onChanged: (v) { setState(() => autoOpen = v); save(); }),
            SwitchListTile(title: const Text('مضاعفة الهدف لتعويض الستوب'), value: boost, onChanged: (v) { setState(() => boost = v); save(); }),
            Text('الرافعة: ${lev.toInt()}x | التكيف: ${adapt.toStringAsFixed(2)}x | تعويض الستوب: ${recPool.toStringAsFixed(2)}\$'),
            Slider(value: lev, min: 5, max: 100, onChanged: (v) { setState(() => lev = v); save(); }),
            const Divider(),
            ...notes.map((n) => Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Text(n, style: const TextStyle(fontSize: 11.5)))),
          ]),
        ]),
      ),
    );
  }
}
