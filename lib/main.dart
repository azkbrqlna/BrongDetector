import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:noise_meter/noise_meter.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:audioplayers/audioplayers.dart';

void main() {
  runApp(const KnalpotDetectorApp());
}

class KnalpotDetectorApp extends StatelessWidget {
  const KnalpotDetectorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Deteksi Knalpot Brong',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.deepPurple,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const KnalpotHomePage(),
    );
  }
}

// Model Data CC Motor
class MotorCC {
  final String name;
  final int cc;
  final double maxDbStandard; // Batas maksimal knalpot standar
  final double maxDbBrong; // Batas mulai dianggap brong

  MotorCC({
    required this.name,
    required this.cc,
    required this.maxDbStandard,
    required this.maxDbBrong,
  });
}

class KnalpotHomePage extends StatefulWidget {
  const KnalpotHomePage({super.key});

  @override
  State<KnalpotHomePage> createState() => _KnalpotHomePageState();
}

class _KnalpotHomePageState extends State<KnalpotHomePage>
    with TickerProviderStateMixin {
  final List<MotorCC> motorTypes = [
    MotorCC(name: "110-125cc", cc: 125, maxDbStandard: 80, maxDbBrong: 85),
    MotorCC(name: "150-160cc", cc: 150, maxDbStandard: 85, maxDbBrong: 90),
    MotorCC(name: "200-250cc", cc: 250, maxDbStandard: 88, maxDbBrong: 93),
    MotorCC(name: "300-400cc", cc: 400, maxDbStandard: 90, maxDbBrong: 95),
    MotorCC(name: "500cc++", cc: 500, maxDbStandard: 92, maxDbBrong: 97),
  ];

  MotorCC? selectedMotor;

  bool _isRecording = false;
  StreamSubscription<NoiseReading>? _noiseSubscription;
  late NoiseMeter _noiseMeter;
  double _currentDecibel = 0.0;
  double _maxDecibel = 0.0;
  double _minDecibel = 120.0;
  double _avgDecibel = 0.0;

  // Chart Variables
  List<FlSpot> _chartDataPoints = [];
  double _timeCounter = 0;
  final int _maxChartPoints = 100;

  // Statistics
  int _totalReadings = 0;
  double _sumDecibels = 0.0;

  // Detection Status
  bool _isBrongDetected = false;
  bool _isAlarmPlaying = false;
  String _knalpotStatus = "Menunggu Test";

  // Audio Player untuk alarm
  final AudioPlayer _audioPlayer = AudioPlayer();

  late AnimationController _pulseController;
  late AnimationController _waveController;
  late AnimationController _alertController;
  late Animation<double> _pulseAnimation;
  late Animation<double> _alertAnimation;

  @override
  void initState() {
    super.initState();
    _noiseMeter = NoiseMeter();

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    )..repeat(reverse: true);

    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2000),
    )..repeat();

    _alertController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    )..repeat(reverse: true);

    _pulseAnimation = Tween<double>(begin: 0.95, end: 1.05).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );

    _alertAnimation = Tween<double>(begin: 1.0, end: 1.1).animate(
      CurvedAnimation(parent: _alertController, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _noiseSubscription?.cancel();
    _pulseController.dispose();
    _waveController.dispose();
    _alertController.dispose();
    _audioPlayer.dispose();
    super.dispose();
  }

  void onError(Object error) {
    print(error);
    setState(() {
      _isRecording = false;
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error: ${error.toString()}'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Future<void> start() async {
    if (selectedMotor == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Pilih CC motor terlebih dahulu!'),
          backgroundColor: Colors.orange,
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }

    var status = await Permission.microphone.request();
    if (status != PermissionStatus.granted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Izin mikrofon diperlukan untuk deteksi suara'),
            backgroundColor: Colors.orange,
          ),
        );
      }
      return;
    }

    try {
      _noiseSubscription = _noiseMeter.noise.listen(onData, onError: onError);

      setState(() {
        _isRecording = true;
        _chartDataPoints.clear();
        _timeCounter = 0;
        _maxDecibel = 0.0;
        _minDecibel = 120.0;
        _avgDecibel = 0.0;
        _totalReadings = 0;
        _sumDecibels = 0.0;
        _isBrongDetected = false;
        _knalpotStatus = "Sedang Mendeteksi...";
      });
    } catch (err) {
      print(err);
      onError(err);
    }
  }

  void stop() async {
    try {
      if (_noiseSubscription != null) {
        _noiseSubscription!.cancel();
        _noiseSubscription = null;
      }
      await _stopAlarm();
      setState(() {
        _isRecording = false;
        if (!_isBrongDetected && _totalReadings > 0) {
          _knalpotStatus = "Knalpot Standar (Aman)";
        }
      });
    } catch (err) {
      print('stopRecorder error: $err');
    }
  }

  Future<void> _playAlarm() async {
    if (_isAlarmPlaying) return;

    try {
      _isAlarmPlaying = true;

      await _audioPlayer.setReleaseMode(ReleaseMode.loop);

      await _audioPlayer.setVolume(1.0);

      await _audioPlayer.play(AssetSource('alarm.mp3'));
    } catch (e) {
      print('Alarm error: $e');
    }
  }

  Future<void> _stopAlarm() async {
    try {
      await _audioPlayer.stop();
      // Kembalikan ke mode stop (agar aman untuk next play)
      await _audioPlayer.setReleaseMode(ReleaseMode.stop);
      _isAlarmPlaying = false;
    } catch (e) {
      print('Stop alarm error: $e');
    }
  }

  void onData(NoiseReading noiseReading) {
    if (!_isRecording || selectedMotor == null) return;

    setState(() {
      _currentDecibel = noiseReading.meanDecibel.clamp(0.0, 120.0);

      // Update Statistics
      _totalReadings++;
      _sumDecibels += _currentDecibel;
      _avgDecibel = _sumDecibels / _totalReadings;
      _maxDecibel = math.max(_maxDecibel, _currentDecibel);
      _minDecibel = math.min(_minDecibel, _currentDecibel);

      if (_currentDecibel >= selectedMotor!.maxDbBrong) {
        if (!_isBrongDetected) {
          _isBrongDetected = true;
          _knalpotStatus = "⚠️ TERDETEKSI KNALPOT BRONG!";
          _playAlarm();
        }
      } else {
        if (_isBrongDetected) {
          _isBrongDetected = false;
          _stopAlarm();
        }

        if (_currentDecibel >= selectedMotor!.maxDbStandard) {
          _knalpotStatus = "Mendekati Batas (Hati-hati)";
        } else {
          _knalpotStatus = "Knalpot Normal";
        }
      }

      _timeCounter++;
      _chartDataPoints.add(FlSpot(_timeCounter, _currentDecibel));

      if (_chartDataPoints.length > _maxChartPoints) {
        _chartDataPoints.removeAt(0);
      }
    });
  }

  Color _getColorForDecibel(double db) {
    if (selectedMotor == null) return Colors.grey;

    if (db >= selectedMotor!.maxDbBrong) return Colors.red;
    if (db >= selectedMotor!.maxDbStandard) return Colors.orange;
    if (db >= selectedMotor!.maxDbStandard * 0.9) return Colors.yellow;
    return Colors.green;
  }

  IconData _getStatusIcon(double db) {
    if (selectedMotor == null) return Icons.help_outline;

    if (db >= selectedMotor!.maxDbBrong) return Icons.warning_amber_rounded;
    if (db >= selectedMotor!.maxDbStandard) return Icons.volume_up;
    return Icons.volume_down;
  }

  String _getHealthAdvice(double db) {
    if (selectedMotor == null) return "";

    if (db >= selectedMotor!.maxDbBrong) {
      return "KNALPOT BRONG TERDETEKSI! Melanggar batas kebisingan!";
    }
    if (db >= selectedMotor!.maxDbStandard) {
      return "Mendekati batas maksimal untuk CC ini";
    }
    return "Knalpot dalam kondisi normal dan aman";
  }

  @override
  Widget build(BuildContext context) {
    Color currentColor = _getColorForDecibel(_currentDecibel);

    return Scaffold(
      body: Container(
        height: double.infinity, // Pastikan background memenuhi layar
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [currentColor.withOpacity(0.1), Colors.black],
          ),
        ),
        child: SafeArea(
          // Gunakan SingleChildScrollView agar tidak overflow di layar kecil
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.all(16.0),
            child: Column(
              children: [
                // Header
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            "Deteksi Knalpot Brong",
                            style: Theme.of(context).textTheme.headlineSmall
                                ?.copyWith(fontWeight: FontWeight.bold),
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            "by Kelompok 5",
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.info_outline),
                      onPressed: () => _showInfoDialog(context),
                    ),
                  ],
                ),

                const SizedBox(height: 16),

                // Dropdown Pilih CC Motor
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.purple.withOpacity(0.5)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        "Pilih Kapasitas Motor:",
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.grey,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      DropdownButtonHideUnderline(
                        child: DropdownButton<MotorCC>(
                          value: selectedMotor,
                          isExpanded: true,
                          isDense: true, // Membuat tampilan lebih compact
                          hint: const Text("-- Pilih CC Motor --"),
                          dropdownColor: Colors.grey[900],
                          items: motorTypes.map((motor) {
                            return DropdownMenuItem(
                              value: motor,
                              child: Text(
                                "${motor.name} (Max: ${motor.maxDbStandard.toInt()} dB)",
                                style: const TextStyle(fontSize: 14),
                                overflow: TextOverflow.ellipsis,
                              ),
                            );
                          }).toList(),
                          onChanged: _isRecording
                              ? null
                              : (value) {
                                  setState(() {
                                    selectedMotor = value;
                                  });
                                },
                        ),
                      ),
                      if (selectedMotor != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            "Batas Standar: ${selectedMotor!.maxDbStandard.toInt()} dB | Brong: ≥${selectedMotor!.maxDbBrong.toInt()} dB",
                            style: TextStyle(
                              fontSize: 11,
                              color: Colors.grey[400],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),

                const SizedBox(height: 20),

                // Main Decibel Display with Animation
                AnimatedBuilder(
                  animation: _isBrongDetected
                      ? _alertAnimation
                      : _pulseAnimation,
                  builder: (context, child) {
                    return Transform.scale(
                      scale: _isRecording
                          ? (_isBrongDetected
                                ? _alertAnimation.value
                                : _pulseAnimation.value)
                          : 1.0,
                      child: Container(
                        width: 220,
                        height: 220,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: RadialGradient(
                            colors: [
                              currentColor.withOpacity(0.4),
                              currentColor.withOpacity(0.2),
                              Colors.transparent,
                            ],
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: currentColor.withOpacity(
                                _isBrongDetected ? 0.8 : 0.5,
                              ),
                              blurRadius: 40,
                              spreadRadius: 10,
                            ),
                          ],
                        ),
                        child: Center(
                          child: Container(
                            width: 180,
                            height: 180,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Colors.black87,
                              border: Border.all(
                                color: currentColor,
                                width: _isBrongDetected ? 6 : 4,
                              ),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  _getStatusIcon(_currentDecibel),
                                  size: 40,
                                  color: currentColor,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  _isRecording
                                      ? _currentDecibel.toStringAsFixed(1)
                                      : "--.-",
                                  style: TextStyle(
                                    fontSize: 48,
                                    fontWeight: FontWeight.bold,
                                    color: currentColor,
                                  ),
                                ),
                                const Text(
                                  "dB",
                                  style: TextStyle(
                                    fontSize: 16,
                                    color: Colors.grey,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),

                const SizedBox(height: 16),

                // Status Badge
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: currentColor.withOpacity(
                      _isBrongDetected ? 0.3 : 0.2,
                    ),
                    borderRadius: BorderRadius.circular(30),
                    border: Border.all(
                      color: currentColor,
                      width: _isBrongDetected ? 3 : 2,
                    ),
                  ),
                  child: Text(
                    _knalpotStatus,
                    style: TextStyle(
                      color: currentColor,
                      fontWeight: FontWeight.bold,
                      fontSize: _isBrongDetected ? 18 : 16,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),

                const SizedBox(height: 8),

                // Health Advice
                if (_isRecording)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Text(
                      _getHealthAdvice(_currentDecibel),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: _isBrongDetected
                            ? Colors.red[300]
                            : Colors.grey[400],
                        fontSize: 12,
                        fontWeight: _isBrongDetected
                            ? FontWeight.bold
                            : FontWeight.normal,
                      ),
                    ),
                  ),

                const SizedBox(height: 20),

                // Statistics Cards
                if (_isRecording && _totalReadings > 0)
                  Row(
                    children: [
                      Expanded(
                        child: _buildStatCard(
                          "Min",
                          _minDecibel.toStringAsFixed(1),
                          Icons.arrow_downward,
                          Colors.blue,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _buildStatCard(
                          "Avg",
                          _avgDecibel.toStringAsFixed(1),
                          Icons.show_chart,
                          Colors.purple,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _buildStatCard(
                          "Max",
                          _maxDecibel.toStringAsFixed(1),
                          Icons.arrow_upward,
                          Colors.orange,
                        ),
                      ),
                    ],
                  ),

                const SizedBox(height: 20),

                // Chart dengan garis batas
                // Menggunakan SizedBox dengan tinggi tetap agar tidak overflow di SingleChildScrollView
                SizedBox(
                  height: 300,
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: currentColor.withOpacity(0.3),
                        width: 2,
                      ),
                    ),
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.timeline,
                                  color: currentColor,
                                  size: 20,
                                ),
                                const SizedBox(width: 8),
                                const Text(
                                  "Grafik Real-time",
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                  ),
                                ),
                              ],
                            ),
                            if (selectedMotor != null)
                              Expanded(
                                // Mencegah overflow legend
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.end,
                                      children: [
                                        Container(
                                          width: 12,
                                          height: 2,
                                          color: Colors.orange,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          "Batas ${selectedMotor!.maxDbStandard.toInt()}dB",
                                          style: const TextStyle(fontSize: 10),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ),
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.end,
                                      children: [
                                        Container(
                                          width: 12,
                                          height: 2,
                                          color: Colors.red,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          "Brong ${selectedMotor!.maxDbBrong.toInt()}dB",
                                          style: const TextStyle(fontSize: 10),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Expanded(
                          child: _chartDataPoints.isEmpty
                              ? Center(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Icon(
                                        Icons.graphic_eq,
                                        size: 60,
                                        color: Colors.grey[700],
                                      ),
                                      const SizedBox(height: 16),
                                      Text(
                                        selectedMotor == null
                                            ? "Pilih CC motor"
                                            : "Menunggu data...",
                                        style: TextStyle(
                                          color: Colors.grey[600],
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              : LineChart(
                                  LineChartData(
                                    lineTouchData: LineTouchData(
                                      touchTooltipData: LineTouchTooltipData(
                                        tooltipBgColor: Colors.blueGrey
                                            .withOpacity(0.8),
                                        getTooltipItems: (touchedBarSpots) {
                                          return touchedBarSpots.map((barSpot) {
                                            return LineTooltipItem(
                                              barSpot.y.toStringAsFixed(1),
                                              const TextStyle(
                                                color: Colors.white,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            );
                                          }).toList();
                                        },
                                      ),
                                    ),
                                    gridData: FlGridData(
                                      show: true,
                                      drawVerticalLine: false,
                                      horizontalInterval: 20,
                                      getDrawingHorizontalLine: (value) {
                                        return FlLine(
                                          color: Colors.white.withOpacity(0.1),
                                          strokeWidth: 1,
                                        );
                                      },
                                    ),
                                    titlesData: FlTitlesData(
                                      show: true,
                                      rightTitles: const AxisTitles(
                                        sideTitles: SideTitles(
                                          showTitles: false,
                                        ),
                                      ),
                                      topTitles: const AxisTitles(
                                        sideTitles: SideTitles(
                                          showTitles: false,
                                        ),
                                      ),
                                      bottomTitles: const AxisTitles(
                                        sideTitles: SideTitles(
                                          showTitles: false,
                                        ),
                                      ),
                                      leftTitles: AxisTitles(
                                        sideTitles: SideTitles(
                                          showTitles: true,
                                          interval: 20,
                                          reservedSize:
                                              35, // Dikurangi sedikit agar lebih rapi
                                          getTitlesWidget: (value, meta) {
                                            return Text(
                                              '${value.toInt()}',
                                              style: const TextStyle(
                                                fontSize: 11,
                                                color: Colors.grey,
                                              ),
                                            );
                                          },
                                        ),
                                      ),
                                    ),
                                    borderData: FlBorderData(
                                      show: true,
                                      border: Border.all(
                                        color: Colors.white.withOpacity(0.1),
                                      ),
                                    ),
                                    extraLinesData: selectedMotor != null
                                        ? ExtraLinesData(
                                            horizontalLines: [
                                              HorizontalLine(
                                                y: selectedMotor!.maxDbStandard,
                                                color: Colors.orange
                                                    .withOpacity(0.7),
                                                strokeWidth: 2,
                                                dashArray: [5, 5],
                                              ),
                                              HorizontalLine(
                                                y: selectedMotor!.maxDbBrong,
                                                color: Colors.red.withOpacity(
                                                  0.7,
                                                ),
                                                strokeWidth: 2,
                                                dashArray: [5, 5],
                                              ),
                                            ],
                                          )
                                        : null,
                                    minX: _chartDataPoints.isNotEmpty
                                        ? _chartDataPoints.first.x
                                        : 0,
                                    maxX: _chartDataPoints.isNotEmpty
                                        ? _chartDataPoints.last.x
                                        : 0,
                                    minY: 0,
                                    maxY: 120,
                                    lineBarsData: [
                                      LineChartBarData(
                                        spots: _chartDataPoints,
                                        isCurved: true,
                                        color: currentColor,
                                        barWidth: 3,
                                        isStrokeCapRound: true,
                                        dotData: const FlDotData(show: false),
                                        belowBarData: BarAreaData(
                                          show: true,
                                          gradient: LinearGradient(
                                            begin: Alignment.topCenter,
                                            end: Alignment.bottomCenter,
                                            colors: [
                                              currentColor.withOpacity(0.4),
                                              currentColor.withOpacity(0.0),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
                // Spacer untuk Floating Action Button
                const SizedBox(height: 80),
              ],
            ),
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _isRecording ? stop : start,
        label: Text(
          _isRecording ? 'STOP' : 'MULAI DETEKSI',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        icon: Icon(_isRecording ? Icons.stop_rounded : Icons.directions_bike),
        backgroundColor: _isRecording
            ? (_isBrongDetected ? Colors.red[900] : Colors.red[700])
            : (selectedMotor == null ? Colors.grey : Colors.green[700]),
        elevation: 8,
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
    );
  }

  Widget _buildStatCard(
    String label,
    String value,
    IconData icon,
    Color color,
  ) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withOpacity(0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withOpacity(0.3)),
      ),
      child: Column(
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(height: 4),
          FittedBox(
            // Mencegah text overflow jika angka terlalu besar
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: color,
              ),
            ),
          ),
          Text(label, style: const TextStyle(fontSize: 11, color: Colors.grey)),
        ],
      ),
    );
  }

  void _showInfoDialog(BuildContext context) {
    final List<Map<String, dynamic>> motorLimits = [
      {
        "cc": "110-125cc",
        "standard": "80 dB",
        "brong": "≥85 dB",
        "color": Colors.green,
      },
      {
        "cc": "150-160cc",
        "standard": "85 dB",
        "brong": "≥90 dB",
        "color": Colors.blue,
      },
      {
        "cc": "200-250cc",
        "standard": "88 dB",
        "brong": "≥93 dB",
        "color": Colors.purple,
      },
      {
        "cc": "300-400cc",
        "standard": "90 dB",
        "brong": "≥95 dB",
        "color": Colors.orange,
      },
      {
        "cc": "500cc+",
        "standard": "92 dB",
        "brong": "≥97 dB",
        "color": Colors.red,
      },
    ];

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.info_outline, color: Colors.blue),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                "Panduan Penggunaan",
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                "Batas dB per Kapasitas Motor:",
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
              const SizedBox(height: 12),

              // Tabel batas dB
              ...motorLimits.map(
                (data) => _buildMotorLimitRow(
                  data['cc'],
                  data['standard'],
                  data['brong'],
                  data['color'],
                ),
              ),

              const Divider(height: 24),

              // Cara Penggunaan
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.blue.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.blue.withOpacity(0.3)),
                ),
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.help_outline, color: Colors.blue, size: 18),
                        SizedBox(width: 8),
                        Text(
                          "Cara Penggunaan:",
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: 8),
                    Text(
                      "1. Pilih kapasitas motor yang akan di-test\n"
                      "2. Dekatkan smartphone ke knalpot (30-50cm)\n"
                      "3. Tekan MULAI DETEKSI\n"
                      "4. Gas motor hingga RPM tinggi\n"
                      "5. Lihat hasil deteksi pada layar",
                      style: TextStyle(fontSize: 12),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 12),

              // Warning
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.red.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.red.withOpacity(0.3)),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      color: Colors.red,
                      size: 20,
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        "Jika terdeteksi KNALPOT BRONG, alarm akan berbunyi otomatis. Knalpot brong dapat melanggar peraturan daerah.",
                        style: TextStyle(fontSize: 12, color: Colors.white70),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 12),

              // Catatan Akurasi
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.orange.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.orange.withOpacity(0.3)),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.lightbulb_outline,
                      color: Colors.orange,
                      size: 20,
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        "Catatan: Aplikasi ini mengukur tingkat kebisingan (dB). Hasil bisa dipengaruhi suara latar.",
                        style: TextStyle(fontSize: 11, color: Colors.white70),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("Mengerti"),
          ),
        ],
      ),
    );
  }

  Widget _buildMotorLimitRow(
    String cc,
    String standard,
    String brong,
    Color color,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6.0),
      child: Row(
        children: [
          Container(
            width: 90,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: color.withOpacity(0.1),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: color),
            ),
            child: Text(
              cc,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: color,
              ),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "Standar: $standard",
                  style: const TextStyle(fontSize: 11),
                ),
                Text(
                  "Brong: $brong",
                  style: const TextStyle(
                    fontSize: 11,
                    color: Colors.red,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
