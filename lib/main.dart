import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  runApp(const MaterialApp(
    debugShowCheckedModeBanner: false,
    home: SudokuHelperPage(),
  ));
}

class _BoardSnapshot {
  final List<int> board;
  final List<bool> isInitial;
  final List<Set<int>> candidates;
  final List<int?> cellColors;
  final int? selectedIndex;

  _BoardSnapshot({
    required this.board,
    required this.isInitial,
    required this.candidates,
    required this.cellColors,
    required this.selectedIndex,
  });

  factory _BoardSnapshot.fromState(
    List<int> board,
    List<bool> isInitial,
    List<Set<int>> candidates,
    List<int?> cellColors,
    int? selectedIndex,
  ) {
    return _BoardSnapshot(
      board: List<int>.from(board),
      isInitial: List<bool>.from(isInitial),
      candidates: candidates.map((s) => Set<int>.from(s)).toList(),
      cellColors: List<int?>.from(cellColors),
      selectedIndex: selectedIndex,
    );
  }
}

class SudokuHelperPage extends StatefulWidget {
  const SudokuHelperPage({super.key});

  @override
  State<SudokuHelperPage> createState() => _SudokuHelperPageState();
}

class _SudokuHelperPageState extends State<SudokuHelperPage> {
  static const String _prefsKey = 'sudoku_helper_saved_state_v1';

  final FocusNode _focusNode = FocusNode();

  // シンプル・カラーリングやチェーン追跡用の6色パレット
  static const List<Color> _paletteColors = [
    Color(0xFFF48FB1), // 0: ピンク (A色)
    Color(0xFF81D4FA), // 1: 水色 (B色)
    Color(0xFFA5D6A7), // 2: 緑
    Color(0xFFCE93D8), // 3: 紫
    Color(0xFFFFCC80), // 4: オレンジ
    Color(0xFFE6EE9C), // 5: ライム
  ];

  // true: 問題入力モード, false: 回答モード
  bool isSetupMode = true;

  // 選択中のマス (0〜80)
  int? selectedIndex;

  // 入力モードで「先に選択してハイライトする数字」(1〜9)
  int? activeInputNum;

  // 回答モードで「先に選択して連続塗りする色インデックス」(0〜5, -1は消しゴム)
  int? activeColorBrush;

  // 盤面の数字 (0は未確定)
  List<int> board = List.filled(81, 0);

  // 問題として最初に入力された固定マスかどうか
  List<bool> isInitial = List.filled(81, false);

  // 各マスの候補数字 (Setで1〜9を管理)
  List<Set<int>> candidates = List.generate(81, (_) => <int>{});

  // 各マスのマーカー色インデックス (nullは無色, 0〜5は_paletteColorsの添字)
  List<int?> cellColors = List<int?>.filled(81, null);

  // Undo履歴スタック
  final List<_BoardSnapshot> _undoStack = [];

  // 起動時のPreferences復元が完了したかどうか
  bool _isPrefsLoaded = false;

  @override
  void initState() {
    super.initState();
    _loadSavedState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _focusNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  Map<String, dynamic> _buildStateMap() {
    return {
      'version': 2,
      'isSetupMode': isSetupMode,
      'selectedIndex': selectedIndex,
      'board': board,
      'isInitial': isInitial,
      'candidates': candidates.map((s) => s.toList()..sort()).toList(),
      'cellColors': cellColors,
    };
  }

  Future<void> _saveStateToPrefs() async {
    if (!_isPrefsLoaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, jsonEncode(_buildStateMap()));
    } catch (_) {
      // ストレージ書き込みエラー時はアプリ動作を優先して無視
    }
  }

  Future<void> _clearSavedStateFromPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefsKey);
    } catch (_) {
      // 無視
    }
  }

  Future<void> _loadSavedState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawJson = prefs.getString(_prefsKey);
      if (rawJson != null && rawJson.isNotEmpty) {
        final decoded = jsonDecode(rawJson);
        if (decoded is Map<String, dynamic>) {
          final rawBoard = decoded['board'];
          if (rawBoard is List && rawBoard.length == 81) {
            final parsedBoard = <int>[];
            bool validBoard = true;
            for (final item in rawBoard) {
              if (item is! int || item < 0 || item > 9) {
                validBoard = false;
                break;
              }
              parsedBoard.add(item);
            }

            if (validBoard) {
              for (int i = 0; i < 81; i++) {
                if (parsedBoard[i] != 0 &&
                    !isValidPlacementOnBoard(parsedBoard, i, parsedBoard[i])) {
                  validBoard = false;
                  break;
                }
              }
            }

            if (validBoard && mounted) {
              final nextSetupMode = decoded['isSetupMode'] is bool
                  ? decoded['isSetupMode'] as bool
                  : true;

              final parsedIsInitial = List<bool>.filled(81, false);
              final rawInitial = decoded['isInitial'];
              if (rawInitial is List && rawInitial.length == 81) {
                for (int i = 0; i < 81; i++) {
                  parsedIsInitial[i] =
                      (rawInitial[i] == true) && parsedBoard[i] != 0;
                }
              } else if (!nextSetupMode) {
                for (int i = 0; i < 81; i++) {
                  parsedIsInitial[i] = parsedBoard[i] != 0;
                }
              }

              final parsedCandidates =
                  List<Set<int>>.generate(81, (_) => <int>{});
              final rawCandidates = decoded['candidates'];
              if (!nextSetupMode &&
                  rawCandidates is List &&
                  rawCandidates.length == 81) {
                for (int i = 0; i < 81; i++) {
                  if (parsedBoard[i] == 0 && rawCandidates[i] is List) {
                    for (final c in rawCandidates[i] as List) {
                      if (c is int && c >= 1 && c <= 9) {
                        parsedCandidates[i].add(c);
                      }
                    }
                  }
                }
              } else if (!nextSetupMode) {
                for (int i = 0; i < 81; i++) {
                  if (parsedBoard[i] == 0) {
                    parsedCandidates[i] = {
                      for (int n = 1; n <= 9; n++)
                        if (isValidPlacementOnBoard(parsedBoard, i, n)) n
                    };
                  }
                }
              }

              final parsedColors = List<int?>.filled(81, null);
              final rawColors = decoded['cellColors'];
              if (rawColors is List && rawColors.length == 81) {
                for (int i = 0; i < 81; i++) {
                  final c = rawColors[i];
                  if (c is int && c >= 0 && c < _paletteColors.length) {
                    parsedColors[i] = c;
                  }
                }
              }

              int? parsedSelected;
              final rawSelected = decoded['selectedIndex'];
              if (rawSelected is int && rawSelected >= 0 && rawSelected < 81) {
                parsedSelected = rawSelected;
              }

              setState(() {
                board = parsedBoard;
                isInitial = parsedIsInitial;
                candidates = parsedCandidates;
                cellColors = parsedColors;
                isSetupMode = nextSetupMode;
                selectedIndex = parsedSelected;
                activeInputNum = null;
                activeColorBrush = null;
              });
            }
          }
        }
      }
    } catch (_) {
      // 破損データ等は無視して初期状態で起動
    } finally {
      _isPrefsLoaded = true;
      await _saveStateToPrefs();
    }
  }

  // 全81マスが埋まり、ルール違反がないか判定
  bool get isBoardSolved {
    for (int i = 0; i < 81; i++) {
      final v = board[i];
      if (v == 0 || !isValidPlacement(i, v)) {
        return false;
      }
    }
    return true;
  }

  // 盤面上に指定数字が9個配置されているか
  bool _isDigitCompleted(int num) {
    return board.where((v) => v == num).length >= 9;
  }

  void _pushUndoSnapshot() {
    _undoStack.add(
      _BoardSnapshot.fromState(
        board,
        isInitial,
        candidates,
        cellColors,
        selectedIndex,
      ),
    );
  }

  void undo() {
    if (_undoStack.isEmpty) return;
    final prev = _undoStack.removeLast();
    setState(() {
      board = List<int>.from(prev.board);
      isInitial = List<bool>.from(prev.isInitial);
      candidates = prev.candidates.map((s) => Set<int>.from(s)).toList();
      cellColors = List<int?>.from(prev.cellColors);
      selectedIndex = prev.selectedIndex;
    });
    _saveStateToPrefs();
  }

  // 次の未確定（0）マスを探す（見つからなければ元のindexを返す）
  int _findNextEmptyCell(int fromIndex, List<int> targetBoard) {
    for (int offset = 1; offset <= 81; offset++) {
      final candidateIdx = (fromIndex + offset) % 81;
      if (targetBoard[candidateIdx] == 0) {
        return candidateIdx;
      }
    }
    return fromIndex;
  }

  Set<int> _computeDefaultCandidates(int index) {
    return {
      for (int n = 1; n <= 9; n++)
        if (isValidPlacement(index, n)) n,
    };
  }

  bool isValidPlacementOnBoard(List<int> targetBoard, int index, int num) {
    if (num == 0) return true;
    int row = index ~/ 9;
    int col = index % 9;
    int boxRow = (row ~/ 3) * 3;
    int boxCol = (col ~/ 3) * 3;

    for (int i = 0; i < 9; i++) {
      int rIdx = row * 9 + i;
      if (rIdx != index && targetBoard[rIdx] == num) return false;

      int cIdx = i * 9 + col;
      if (cIdx != index && targetBoard[cIdx] == num) return false;

      int bIdx = (boxRow + i ~/ 3) * 9 + (boxCol + i % 3);
      if (bIdx != index && targetBoard[bIdx] == num) return false;
    }
    return true;
  }

  bool isValidPlacement(int index, int num) {
    return isValidPlacementOnBoard(board, index, num);
  }

  void showErrorAlert(String message) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('ルール違反・エラー'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              _focusNode.requestFocus();
            },
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  String _export81Chars() {
    return board.map((v) => v == 0 ? '.' : '$v').join();
  }

  String _exportJson() {
    return const JsonEncoder.withIndent('  ').convert(_buildStateMap());
  }

  bool _importFromText(String rawText) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) {
      showErrorAlert('読み込むデータが入力されていません。');
      return false;
    }

    if (trimmed.startsWith('{')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is! Map<String, dynamic>) {
          showErrorAlert('JSONの形式が正しくありません。');
          return false;
        }
        final rawBoard = decoded['board'];
        if (rawBoard is! List || rawBoard.length != 81) {
          showErrorAlert('JSONの board は81要素の配列である必要があります。');
          return false;
        }
        final parsedBoard = <int>[];
        for (final item in rawBoard) {
          if (item is! int || item < 0 || item > 9) {
            showErrorAlert('board には 0〜9 の整数を指定してください。');
            return false;
          }
          parsedBoard.add(item);
        }

        for (int i = 0; i < 81; i++) {
          if (parsedBoard[i] != 0 &&
              !isValidPlacementOnBoard(parsedBoard, i, parsedBoard[i])) {
            showErrorAlert('読み込んだ盤面に数独のルール違反（重複）があります。');
            return false;
          }
        }

        final nextSetupMode = decoded['isSetupMode'] is bool
            ? decoded['isSetupMode'] as bool
            : false;

        final parsedIsInitial = List<bool>.filled(81, false);
        final rawInitial = decoded['isInitial'];
        if (rawInitial is List && rawInitial.length == 81) {
          for (int i = 0; i < 81; i++) {
            parsedIsInitial[i] =
                (rawInitial[i] == true) && parsedBoard[i] != 0;
          }
        } else if (!nextSetupMode) {
          for (int i = 0; i < 81; i++) {
            parsedIsInitial[i] = parsedBoard[i] != 0;
          }
        }

        final parsedCandidates =
            List<Set<int>>.generate(81, (_) => <int>{});
        final rawCandidates = decoded['candidates'];
        if (!nextSetupMode &&
            rawCandidates is List &&
            rawCandidates.length == 81) {
          for (int i = 0; i < 81; i++) {
            if (parsedBoard[i] == 0 && rawCandidates[i] is List) {
              for (final c in rawCandidates[i] as List) {
                if (c is int && c >= 1 && c <= 9) {
                  parsedCandidates[i].add(c);
                }
              }
            }
          }
        } else if (!nextSetupMode) {
          for (int i = 0; i < 81; i++) {
            if (parsedBoard[i] == 0) {
              parsedCandidates[i] = {
                for (int n = 1; n <= 9; n++)
                  if (isValidPlacementOnBoard(parsedBoard, i, n)) n
              };
            }
          }
        }

        final parsedColors = List<int?>.filled(81, null);
        final rawColors = decoded['cellColors'];
        if (rawColors is List && rawColors.length == 81) {
          for (int i = 0; i < 81; i++) {
            final c = rawColors[i];
            if (c is int && c >= 0 && c < _paletteColors.length) {
              parsedColors[i] = c;
            }
          }
        }

        _pushUndoSnapshot();
        setState(() {
          board = parsedBoard;
          isInitial = parsedIsInitial;
          candidates = parsedCandidates;
          cellColors = parsedColors;
          isSetupMode = nextSetupMode;
          activeInputNum = null;
          activeColorBrush = null;
          selectedIndex = null;
        });
        _saveStateToPrefs();
        return true;
      } catch (e) {
        showErrorAlert('JSONの解析に失敗しました: $e');
        return false;
      }
    }

    final compact = trimmed.replaceAll(RegExp(r'\s+'), '');
    if (compact.length != 81) {
      showErrorAlert(
        '81文字の盤面データ（1〜9と . または 0）か、JSON形式で入力してください（現在 ${compact.length} 文字）。',
      );
      return false;
    }

    final parsedBoard = <int>[];
    for (int i = 0; i < 81; i++) {
      final ch = compact[i];
      if (ch == '.' || ch == '0') {
        parsedBoard.add(0);
      } else {
        final v = int.tryParse(ch);
        if (v == null || v < 1 || v > 9) {
          showErrorAlert('使用できない文字「$ch」が含まれています。');
          return false;
        }
        parsedBoard.add(v);
      }
    }

    for (int i = 0; i < 81; i++) {
      if (parsedBoard[i] != 0 &&
          !isValidPlacementOnBoard(parsedBoard, i, parsedBoard[i])) {
        showErrorAlert('読み込んだ盤面に数独のルール違反（重複）があります。');
        return false;
      }
    }

    _pushUndoSnapshot();
    setState(() {
      board = parsedBoard;
      isInitial = List<bool>.filled(81, false);
      candidates = List.generate(81, (_) => <int>{});
      cellColors = List<int?>.filled(81, null);
      isSetupMode = true;
      activeInputNum = null;
      activeColorBrush = null;
      selectedIndex = null;
    });
    _saveStateToPrefs();
    return true;
  }

  void _showTransferDialog() {
    final jsonController = TextEditingController(text: _exportJson());
    final line81Controller = TextEditingController(text: _export81Chars());
    final importController = TextEditingController();

    showDialog(
      context: context,
      builder: (dialogContext) {
        return DefaultTabController(
          length: 2,
          child: AlertDialog(
            title: const Text('データの書き出し・読み込み'),
            content: SizedBox(
              width: 460,
              height: 360,
              child: Column(
                children: [
                  const TabBar(
                    tabs: [
                      Tab(text: '書き出し'),
                      Tab(text: '読み込み'),
                    ],
                  ),
                  Expanded(
                    child: TabBarView(
                      children: [
                        SingleChildScrollView(
                          padding: const EdgeInsets.only(top: 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                '81文字フォーマット（問題入力用）',
                                style: TextStyle(fontWeight: FontWeight.bold),
                              ),
                              const SizedBox(height: 6),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: line81Controller,
                                      readOnly: true,
                                      style: const TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 12,
                                      ),
                                      decoration: const InputDecoration(
                                        border: OutlineInputBorder(),
                                        isDense: true,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  IconButton(
                                    icon: const Icon(Icons.copy),
                                    tooltip: 'コピー',
                                    onPressed: () {
                                      Clipboard.setData(ClipboardData(
                                          text: line81Controller.text));
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        const SnackBar(
                                          content: Text('81文字データをコピーしました'),
                                          duration: Duration(seconds: 1),
                                        ),
                                      );
                                    },
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text(
                                    'JSONフォーマット（候補・色・状態含む）',
                                    style:
                                        TextStyle(fontWeight: FontWeight.bold),
                                  ),
                                  TextButton.icon(
                                    icon: const Icon(Icons.copy, size: 16),
                                    label: const Text('コピー'),
                                    onPressed: () {
                                      Clipboard.setData(ClipboardData(
                                          text: jsonController.text));
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        const SnackBar(
                                          content: Text('JSONデータをコピーしました'),
                                          duration: Duration(seconds: 1),
                                        ),
                                      );
                                    },
                                  ),
                                ],
                              ),
                              TextField(
                                controller: jsonController,
                                readOnly: true,
                                maxLines: 8,
                                style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 11,
                                ),
                                decoration: const InputDecoration(
                                  border: OutlineInputBorder(),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                '81文字文字列（1〜9と . または 0）または JSON を貼り付け:',
                                style: TextStyle(fontSize: 12),
                              ),
                              const SizedBox(height: 8),
                              Expanded(
                                child: TextField(
                                  controller: importController,
                                  maxLines: null,
                                  expands: true,
                                  style: const TextStyle(
                                    fontFamily: 'monospace',
                                    fontSize: 12,
                                  ),
                                  decoration: const InputDecoration(
                                    hintText:
                                        '例: 53..7....6..195....98....6.8...6...34..8.3..17...2...6.6....28....419..5....8..79',
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Align(
                                alignment: Alignment.centerRight,
                                child: ElevatedButton.icon(
                                  icon: const Icon(Icons.file_open),
                                  label: const Text('読み込む'),
                                  onPressed: () {
                                    final ok =
                                        _importFromText(importController.text);
                                    if (ok) {
                                      Navigator.pop(dialogContext);
                                      _focusNode.requestFocus();
                                    }
                                  },
                                ),
                              ),
                            ],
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
                onPressed: () {
                  Navigator.pop(dialogContext);
                  _focusNode.requestFocus();
                },
                child: const Text('閉じる'),
              ),
            ],
          ),
        );
      },
    ).whenComplete(() {
      jsonController.dispose();
      line81Controller.dispose();
      importController.dispose();
    });
  }

  void startSolvingMode() {
    _pushUndoSnapshot();
    setState(() {
      isSetupMode = false;
      activeInputNum = null;
      activeColorBrush = null;
      for (int i = 0; i < 81; i++) {
        if (board[i] != 0) {
          isInitial[i] = true;
          candidates[i].clear();
        } else {
          isInitial[i] = false;
          candidates[i] = _computeDefaultCandidates(i);
        }
      }
    });
    _saveStateToPrefs();
  }

  void _notifyIfSolved(bool wasSolved) {
    if (!isSetupMode && !wasSolved && isBoardSolved && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('全81マスが埋まりました！数独クリアです。'),
          duration: Duration(seconds: 3),
        ),
      );
    }
  }

  void applyNumberToCell(int idx, int num, {bool advanceToEmpty = false}) {
    if (!isSetupMode && isInitial[idx]) return;

    if (num == 0) {
      if (board[idx] == 0) return;
      _pushUndoSnapshot();
      setState(() {
        board[idx] = 0;
        if (!isSetupMode) {
          candidates[idx] = _computeDefaultCandidates(idx);
        }
      });
      _saveStateToPrefs();
      return;
    }

    if (board[idx] == num) {
      if (advanceToEmpty && isSetupMode) {
        setState(() {
          selectedIndex = _findNextEmptyCell(idx, board);
        });
        _saveStateToPrefs();
      }
      return;
    }

    if (!isValidPlacement(idx, num)) {
      showErrorAlert('同じ行・列・3×3のブロック内にすでに「$num」が存在します。');
      return;
    }

    _pushUndoSnapshot();
    final wasSolved = !isSetupMode && isBoardSolved;
    setState(() {
      board[idx] = num;
      if (!isSetupMode) {
        candidates[idx].clear();
        removeCandidateFromPeers(idx, num);
      } else if (advanceToEmpty) {
        selectedIndex = _findNextEmptyCell(idx, board);
      }
    });
    _saveStateToPrefs();
    _notifyIfSolved(wasSolved);
  }

  // 選択中セルの候補を、現在盤面で置ける有効な候補集合にリセット
  void resetSelectedCellCandidates() {
    if (isSetupMode || selectedIndex == null) return;
    final idx = selectedIndex!;
    if (board[idx] != 0 || isInitial[idx]) return;

    final nextCandidates = _computeDefaultCandidates(idx);
    if (candidates[idx].length == nextCandidates.length &&
        candidates[idx].containsAll(nextCandidates)) {
      return;
    }

    _pushUndoSnapshot();
    setState(() {
      candidates[idx] = nextCandidates;
    });
    _saveStateToPrefs();
  }

  // 指定セルに色を塗る（colorIdx == null は消去、同じ色ならトグル消去も可）
  void _applyColorToCell(int idx, int? colorIdx, {bool toggleSame = false}) {
    final nextColor =
        (toggleSame && cellColors[idx] == colorIdx) ? null : colorIdx;
    if (cellColors[idx] == nextColor) return;

    _pushUndoSnapshot();
    setState(() {
      cellColors[idx] = nextColor;
    });
    _saveStateToPrefs();
  }

  // カラーパレットボタン押下時の挙動
  void onColorPalettePressed(int colorIdx) {
    if (isSetupMode) return;

    if (activeColorBrush != null) {
      setState(() {
        activeColorBrush = (activeColorBrush == colorIdx) ? null : colorIdx;
      });
      return;
    }

    if (selectedIndex != null) {
      _applyColorToCell(selectedIndex!, colorIdx, toggleSame: true);
    } else {
      setState(() {
        activeColorBrush = colorIdx;
      });
    }
  }

  // 色ブラシ（連続塗りモード）のON/OFF切り替え
  void toggleColorBrush(int colorIdx) {
    if (isSetupMode) return;
    setState(() {
      activeColorBrush = (activeColorBrush == colorIdx) ? null : colorIdx;
    });
  }

  // 盤面全体のセルマーカー色をすべて消去
  void clearAllCellColors() {
    if (cellColors.every((c) => c == null)) return;
    _pushUndoSnapshot();
    setState(() {
      cellColors = List<int?>.filled(81, null);
    });
    _saveStateToPrefs();
  }

  void onNumberButtonPressed(int num) {
    if (isSetupMode) {
      setState(() {
        activeInputNum = (activeInputNum == num) ? null : num;
      });
      return;
    }

    if (selectedIndex != null) {
      applyNumberToCell(selectedIndex!, num);
    }
  }

  void onCellTapped(int index) {
    _focusNode.requestFocus();

    if (isSetupMode) {
      if (activeInputNum != null) {
        if (board[index] == activeInputNum) {
          setState(() {
            selectedIndex = index;
          });
          applyNumberToCell(index, 0);
        } else {
          if (!isValidPlacement(index, activeInputNum!)) {
            setState(() {
              selectedIndex = index;
            });
            showErrorAlert(
                '同じ行・列・3×3のブロック内にすでに「$activeInputNum」が存在します。');
            return;
          }
          _pushUndoSnapshot();
          setState(() {
            board[index] = activeInputNum!;
            selectedIndex = index;
          });
          _saveStateToPrefs();
        }
        return;
      }

      setState(() {
        selectedIndex = index;
      });
      _saveStateToPrefs();
      return;
    }

    // 回答モード：連続塗りブラシが有効ならタップしたセルを塗り分け
    if (activeColorBrush != null) {
      setState(() {
        selectedIndex = index;
      });
      final targetColor = activeColorBrush == -1 ? null : activeColorBrush;
      _applyColorToCell(index, targetColor, toggleSame: true);
      return;
    }

    setState(() {
      selectedIndex = index;
    });
    _saveStateToPrefs();
  }

  // 選択中のセル内の特定候補数字をタップしたときの切り替え
  void onCellCandidateTapped(int index, int candidateNum) {
    _focusNode.requestFocus();
    if (isSetupMode || board[index] != 0) return;

    // 連続塗りブラシが有効な場合は通常のセルタップ（塗り分け）として処理
    if (activeColorBrush != null) {
      onCellTapped(index);
      return;
    }

    // まだ選択されていないセルなら、誤タップ防止のためまずそのセルを選択する
    if (selectedIndex != index) {
      setState(() {
        selectedIndex = index;
      });
      _saveStateToPrefs();
      return;
    }

    toggleCandidate(candidateNum);
  }

  // 候補が1つになった未確定セルをダブルクリックするとその数字で確定する
  void onCellDoubleTapped(int index) {
    _focusNode.requestFocus();
    if (isSetupMode || isInitial[index] || board[index] != 0) return;
    if (candidates[index].length != 1) return;

    final onlyCandidate = candidates[index].first;
    applyNumberToCell(index, onlyCandidate);
  }

  void moveSelection(int dRow, int dCol) {
    final current = selectedIndex ?? 40;
    final row = current ~/ 9;
    final col = current % 9;
    final nextRow = (row + dRow + 9) % 9;
    final nextCol = (col + dCol + 9) % 9;
    final nextIndex = nextRow * 9 + nextCol;

    setState(() {
      selectedIndex = nextIndex;
    });

    if (isSetupMode && activeInputNum != null) {
      applyNumberToCell(nextIndex, activeInputNum!, advanceToEmpty: false);
    } else if (!isSetupMode && activeColorBrush != null) {
      final targetColor = activeColorBrush == -1 ? null : activeColorBrush;
      _applyColorToCell(nextIndex, targetColor, toggleSame: false);
    } else {
      _saveStateToPrefs();
    }
  }

  void removeCandidateFromPeers(int index, int num) {
    int row = index ~/ 9;
    int col = index % 9;
    int boxRow = (row ~/ 3) * 3;
    int boxCol = (col ~/ 3) * 3;

    for (int i = 0; i < 9; i++) {
      candidates[row * 9 + i].remove(num);
      candidates[i * 9 + col].remove(num);
      candidates[(boxRow + i ~/ 3) * 9 + (boxCol + i % 3)].remove(num);
    }
  }

  void toggleCandidate(int num) {
    if (selectedIndex == null || isSetupMode) return;
    int idx = selectedIndex!;
    if (board[idx] != 0) return;

    _pushUndoSnapshot();
    setState(() {
      if (candidates[idx].contains(num)) {
        candidates[idx].remove(num);
      } else {
        candidates[idx].add(num);
      }
    });
    _saveStateToPrefs();
  }

  int? _extractDigitFromKey(LogicalKeyboardKey key) {
    switch (key) {
      case LogicalKeyboardKey.digit1:
      case LogicalKeyboardKey.numpad1:
        return 1;
      case LogicalKeyboardKey.digit2:
      case LogicalKeyboardKey.numpad2:
        return 2;
      case LogicalKeyboardKey.digit3:
      case LogicalKeyboardKey.numpad3:
        return 3;
      case LogicalKeyboardKey.digit4:
      case LogicalKeyboardKey.numpad4:
        return 4;
      case LogicalKeyboardKey.digit5:
      case LogicalKeyboardKey.numpad5:
        return 5;
      case LogicalKeyboardKey.digit6:
      case LogicalKeyboardKey.numpad6:
        return 6;
      case LogicalKeyboardKey.digit7:
      case LogicalKeyboardKey.numpad7:
        return 7;
      case LogicalKeyboardKey.digit8:
      case LogicalKeyboardKey.numpad8:
        return 8;
      case LogicalKeyboardKey.digit9:
      case LogicalKeyboardKey.numpad9:
        return 9;
      default:
        final parsed = int.tryParse(key.keyLabel);
        if (parsed != null && parsed >= 1 && parsed <= 9) return parsed;
        return null;
    }
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    final key = event.logicalKey;
    final isMetaOrCtrl = HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;

    if (isMetaOrCtrl && key == LogicalKeyboardKey.keyZ) {
      undo();
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.arrowUp) {
      moveSelection(-1, 0);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      moveSelection(1, 0);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      moveSelection(0, -1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      moveSelection(0, 1);
      return KeyEventResult.handled;
    }

    final num = _extractDigitFromKey(key);
    if (num != null) {
      if (isSetupMode) {
        if (activeInputNum != null) {
          setState(() {
            activeInputNum = num;
          });
        } else if (selectedIndex != null) {
          applyNumberToCell(selectedIndex!, num, advanceToEmpty: true);
        }
      } else if (selectedIndex != null) {
        applyNumberToCell(selectedIndex!, num);
      }
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.digit0 ||
        key == LogicalKeyboardKey.numpad0 ||
        key.keyLabel == '0' ||
        key == LogicalKeyboardKey.backspace ||
        key == LogicalKeyboardKey.delete) {
      if (selectedIndex != null) {
        applyNumberToCell(selectedIndex!, 0);
      }
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.escape) {
      setState(() {
        selectedIndex = null;
        if (isSetupMode) activeInputNum = null;
        activeColorBrush = null;
      });
      _saveStateToPrefs();
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  int? _getHighlightNumber() {
    if (isSetupMode) {
      if (activeInputNum != null) return activeInputNum;
      if (selectedIndex != null && board[selectedIndex!] != 0) {
        return board[selectedIndex!];
      }
      return null;
    }

    if (selectedIndex != null && board[selectedIndex!] != 0) {
      return board[selectedIndex!];
    }
    return null;
  }

  Color _getCellBackgroundColor(int index) {
    final int? markerColorIdx = !isSetupMode ? cellColors[index] : null;
    final bool isSelected = selectedIndex == index;

    if (markerColorIdx != null) {
      final base = _paletteColors[markerColorIdx];
      return base.withValues(alpha: isSelected ? 0.85 : 0.55);
    }

    if (isSelected) {
      return Colors.blue.withValues(alpha: 0.28);
    }

    int? highlightNum = _getHighlightNumber();
    if (highlightNum != null && board[index] == highlightNum) {
      return Colors.amber.withValues(alpha: 0.35);
    }

    if (!isSetupMode && selectedIndex != null) {
      int selRow = selectedIndex! ~/ 9;
      int selCol = selectedIndex! % 9;
      int selBoxRow = (selRow ~/ 3) * 3;
      int selBoxCol = (selCol ~/ 3) * 3;

      int row = index ~/ 9;
      int col = index % 9;
      int boxRow = (row ~/ 3) * 3;
      int boxCol = (col ~/ 3) * 3;

      bool sameLineOrBox = row == selRow ||
          col == selCol ||
          (boxRow == selBoxRow && boxCol == selBoxCol);
      if (sameLineOrBox) {
        return Colors.blue.withValues(alpha: 0.08);
      }
    }

    if (!isSetupMode && isBoardSolved) {
      return Colors.teal.withValues(alpha: 0.14);
    }

    return isInitial[index] ? Colors.grey.shade200 : Colors.white;
  }

  Widget _buildBoardGrid(double size) {
    return SizedBox(
      width: size,
      height: size,
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(color: Colors.black, width: 2.5),
        ),
        child: GridView.builder(
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 9,
          ),
          itemCount: 81,
          itemBuilder: (context, index) => _buildCell(index, size / 9),
        ),
      ),
    );
  }

  Widget _buildStatusBanner(bool solved) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (solved)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.fromLTRB(12, 6, 12, 0),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.teal.shade50,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.teal.shade300),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.check_circle, color: Colors.teal.shade700, size: 18),
                const SizedBox(width: 6),
                Text(
                  '完了！全81マスが正しく埋まりました',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: Colors.teal.shade900,
                  ),
                ),
              ],
            ),
          ),
        if (isSetupMode && activeInputNum != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '「$activeInputNum」を選択中：マスをクリック／矢印キーで連続入力',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: Colors.blue.shade800,
              ),
            ),
          ),
        if (!isSetupMode && activeColorBrush != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              activeColorBrush == -1
                  ? '色消しゴムモード：クリック／矢印キーでセルの色を消去（Escで終了）'
                  : '連続塗りモード中：クリック／矢印キーで塗り分け（Escで終了）',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: Colors.deepPurple.shade700,
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final solved = !isSetupMode && isBoardSolved;

    return Focus(
      focusNode: _focusNode,
      onKeyEvent: _handleKeyEvent,
      child: Scaffold(
        appBar: AppBar(
          toolbarHeight: 46,
          title: Text(
            isSetupMode ? '1. 問題の入力' : '2. 回答・候補ヘルパー',
            style: const TextStyle(fontSize: 18),
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.swap_horiz),
              tooltip: '書き出し・読み込み',
              onPressed: _showTransferDialog,
            ),
            IconButton(
              icon: const Icon(Icons.undo),
              tooltip: '1手戻す',
              onPressed: _undoStack.isEmpty ? null : undo,
            ),
            if (isSetupMode)
              TextButton(
                onPressed: startSolvingMode,
                child: const Text(
                  '入力完了 →',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
              )
            else
              TextButton(
                onPressed: () {
                  _pushUndoSnapshot();
                  setState(() {
                    isSetupMode = true;
                    activeInputNum = null;
                    activeColorBrush = null;
                    selectedIndex = null;
                    board = List.filled(81, 0);
                    isInitial = List.filled(81, false);
                    candidates = List.generate(81, (_) => <int>{});
                    cellColors = List<int?>.filled(81, null);
                  });
                  _clearSavedStateFromPrefs();
                },
                child: const Text('リセット'),
              ),
          ],
        ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              // iPad 横画面（幅が十分あり、横長）のときは左右2カラムで全要素を表示
              final bool isWideLandscape = constraints.maxWidth >= 720 &&
                  constraints.maxWidth > constraints.maxHeight * 1.15;

              if (isWideLandscape) {
                final double boardSize = math.max(
                  240.0,
                  math.min(
                    constraints.maxHeight - 16.0,
                    constraints.maxWidth * 0.56,
                  ),
                );

                return Padding(
                  padding: const EdgeInsets.all(8.0),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Center(child: _buildBoardGrid(boardSize)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              _buildStatusBanner(solved),
                              const SizedBox(height: 8),
                              _buildControlPanel(),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }

              // 縦画面（iPad Chrome ポートレート含む）：
              // 操作パネルに必要な高さを確保したうえで盤面サイズを自動調整
              final double reservedControlHeight = isSetupMode ? 76.0 : 172.0;
              final double maxBoardByHeight =
                  constraints.maxHeight - reservedControlHeight - 16.0;
              final double maxBoardByWidth = constraints.maxWidth - 16.0;
              final double boardSize = math.max(
                220.0,
                math.min(maxBoardByWidth, maxBoardByHeight),
              );

              return Column(
                children: [
                  _buildStatusBanner(solved),
                  Expanded(
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8.0, vertical: 4.0),
                        child: _buildBoardGrid(boardSize),
                      ),
                    ),
                  ),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: constraints.maxHeight * 0.42,
                    ),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.only(bottom: 8.0),
                      child: _buildControlPanel(),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildCell(int index, double cellSize) {
    int row = index ~/ 9;
    int col = index % 9;
    int val = board[index];
    int? highlightNum = _getHighlightNumber();
    bool isSelected = selectedIndex == index;
    bool hasMarkerColor = !isSetupMode && cellColors[index] != null;
    bool canDoubleTapConfirm = !isSetupMode &&
        !isInitial[index] &&
        val == 0 &&
        candidates[index].length == 1;

    final double valueFontSize = (cellSize * 0.52).clamp(15.0, 26.0);
    final double candidateFontSize = (cellSize * 0.24).clamp(9.0, 14.0);

    Border border = Border(
      top: BorderSide(
          width: row % 3 == 0 ? 1.8 : 0.6, color: Colors.black87),
      left: BorderSide(
          width: col % 3 == 0 ? 1.8 : 0.6, color: Colors.black87),
    );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onCellTapped(index),
      onDoubleTap: canDoubleTapConfirm ? () => onCellDoubleTapped(index) : null,
      child: Container(
        decoration: BoxDecoration(
          border: border,
          color: _getCellBackgroundColor(index),
        ),
        child: Container(
          decoration: isSelected && hasMarkerColor
              ? BoxDecoration(
                  border: Border.all(color: Colors.blue.shade800, width: 2.0),
                )
              : null,
          child: val != 0
              ? Center(
                  child: Text(
                    '$val',
                    style: TextStyle(
                      fontSize: valueFontSize,
                      fontWeight: isInitial[index] || val == highlightNum
                          ? FontWeight.bold
                          : FontWeight.w500,
                      color: val == highlightNum
                          ? Colors.indigo.shade900
                          : (isInitial[index]
                              ? Colors.black87
                              : Colors.blue.shade700),
                    ),
                  ),
                )
              : (!isSetupMode
                  ? GridView.count(
                      crossAxisCount: 3,
                      physics: const NeverScrollableScrollPhysics(),
                      padding: EdgeInsets.zero,
                      children: List.generate(9, (i) {
                        int candidateNum = i + 1;
                        bool hasCandidate =
                            candidates[index].contains(candidateNum);
                        bool isHighlightedCandidate =
                            hasCandidate && candidateNum == highlightNum;

                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () =>
                              onCellCandidateTapped(index, candidateNum),
                          onDoubleTap: canDoubleTapConfirm
                              ? () => onCellDoubleTapped(index)
                              : null,
                          child: Container(
                            alignment: Alignment.center,
                            decoration: isHighlightedCandidate
                                ? BoxDecoration(
                                    color: Colors.amber.withValues(alpha: 0.45),
                                    borderRadius: BorderRadius.circular(2),
                                  )
                                : null,
                            child: Text(
                              hasCandidate ? '$candidateNum' : '',
                              style: TextStyle(
                                fontSize: candidateFontSize,
                                height: 1.0,
                                fontWeight: isHighlightedCandidate
                                    ? FontWeight.bold
                                    : FontWeight.w600,
                                color: isHighlightedCandidate
                                    ? Colors.indigo.shade900
                                    : Colors.black87,
                              ),
                            ),
                          ),
                        );
                      }),
                    )
                  : const SizedBox.shrink()),
        ),
      ),
    );
  }

  Widget _buildControlPanel() {
    final bool canResetCandidates = !isSetupMode &&
        selectedIndex != null &&
        board[selectedIndex!] == 0 &&
        !isInitial[selectedIndex!];
    final bool hasAnyColoredCell = cellColors.any((c) => c != null);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10.0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 1〜9 の大きめボタン（確定 / 入力モードではペン選択）
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              ...List.generate(9, (i) {
                int num = i + 1;
                bool isActivePen = isSetupMode && activeInputNum == num;
                bool isCompleted = _isDigitCompleted(num);

                Color? bgColor;
                Color? fgColor;
                if (isActivePen) {
                  bgColor = Colors.amber;
                  fgColor = Colors.black;
                } else if (isCompleted) {
                  bgColor = Colors.grey.shade800;
                  fgColor = Colors.grey.shade300;
                }

                return Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2.0),
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size(0, 40),
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        backgroundColor: bgColor,
                        foregroundColor: fgColor,
                      ),
                      onPressed: () {
                        _focusNode.requestFocus();
                        onNumberButtonPressed(num);
                      },
                      child: Text(
                        '$num',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: isActivePen || isCompleted
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                      ),
                    ),
                  ),
                );
              }),
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.backspace_outlined),
                onPressed: () {
                  _focusNode.requestFocus();
                  if (selectedIndex != null) {
                    applyNumberToCell(selectedIndex!, 0);
                  }
                },
              ),
            ],
          ),

          // 回答モードのみ表示：1〜9 の小さめボタン（候補のトグル）＋色分けパレット
          if (!isSetupMode) ...[
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                const Text(
                  '候補メモ（選択中セル内タップでもON/OFF可）',
                  style: TextStyle(fontSize: 11, color: Colors.grey),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.refresh, size: 14),
                  label: const Text(
                    '候補リセット',
                    style: TextStyle(fontSize: 12),
                  ),
                  style: TextButton.styleFrom(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: canResetCandidates
                      ? () {
                          _focusNode.requestFocus();
                          resetSelectedCellCandidates();
                        }
                      : null,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: List.generate(9, (i) {
                int num = i + 1;
                bool isCandidateActive = selectedIndex != null &&
                    candidates[selectedIndex!].contains(num);
                bool isCompleted = _isDigitCompleted(num);

                Color? bgColor;
                Color? fgColor;
                BorderSide? side;
                if (isCompleted) {
                  bgColor = Colors.grey.shade800;
                  fgColor = Colors.grey.shade300;
                  side = BorderSide(color: Colors.grey.shade700);
                } else if (isCandidateActive) {
                  bgColor = Colors.amber.shade100;
                }

                return Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2.0),
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 32),
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        backgroundColor: bgColor,
                        foregroundColor: fgColor,
                        side: side,
                      ),
                      onPressed: () {
                        _focusNode.requestFocus();
                        toggleCandidate(num);
                      },
                      child: Text(
                        '$num',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight:
                              isCompleted ? FontWeight.bold : FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                );
              }),
            ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              runSpacing: 4,
              children: [
                const Text(
                  'セル色分け：',
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                ),
                ...List.generate(_paletteColors.length, (i) {
                  final color = _paletteColors[i];
                  final bool isBrushActive = activeColorBrush == i;
                  final bool isSelectedCellColor =
                      selectedIndex != null && cellColors[selectedIndex!] == i;

                  return InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () {
                      _focusNode.requestFocus();
                      onColorPalettePressed(i);
                    },
                    onLongPress: () {
                      _focusNode.requestFocus();
                      toggleColorBrush(i);
                    },
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isBrushActive
                              ? Colors.black
                              : (isSelectedCellColor
                                  ? Colors.blue.shade800
                                  : Colors.black26),
                          width: isBrushActive || isSelectedCellColor
                              ? 2.5
                              : 1.0,
                        ),
                      ),
                      child: isBrushActive
                          ? const Icon(Icons.brush,
                              size: 15, color: Colors.black87)
                          : (isSelectedCellColor
                              ? const Icon(Icons.check,
                                  size: 15, color: Colors.black87)
                              : null),
                    ),
                  );
                }),
                // 選択セルの色消去 / 色消しゴムモード
                InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () {
                    _focusNode.requestFocus();
                    if (activeColorBrush == -1) {
                      setState(() => activeColorBrush = null);
                    } else if (selectedIndex != null) {
                      _applyColorToCell(selectedIndex!, null);
                    } else {
                      setState(() => activeColorBrush = -1);
                    }
                  },
                  onLongPress: () {
                    _focusNode.requestFocus();
                    toggleColorBrush(-1);
                  },
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: activeColorBrush == -1
                            ? Colors.black
                            : Colors.grey.shade400,
                        width: activeColorBrush == -1 ? 2.5 : 1.0,
                      ),
                    ),
                    child: const Icon(Icons.format_color_reset,
                        size: 16, color: Colors.black54),
                  ),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: hasAnyColoredCell
                      ? () {
                          _focusNode.requestFocus();
                          clearAllCellColors();
                        }
                      : null,
                  child: const Text(
                    '全色クリア',
                    style: TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}