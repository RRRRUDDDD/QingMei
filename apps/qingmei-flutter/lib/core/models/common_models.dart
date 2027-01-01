// Strongly-typed Dart DTOs mapping 1-to-1 with `crates/qingmei-shared/src/common.rs`.

enum BusinessType {
  fakao,
  fashuo;

  String toJson() => name;

  static BusinessType fromJson(dynamic raw) {
    if (raw is String) {
      return raw == 'fashuo' || raw == '90' ? BusinessType.fashuo : BusinessType.fakao;
    }
    if (raw is num && raw.toInt() == 90) return BusinessType.fashuo;
    return BusinessType.fakao;
  }

  int get id => this == BusinessType.fakao ? 104 : 90;
  String get displayName => this == BusinessType.fakao ? '法考' : '法硕';
}

enum UiThemeMode {
  system,
  light,
  dark;

  String toJson() => name;

  static UiThemeMode fromJson(dynamic raw) {
    switch (raw) {
      case 'light':
        return UiThemeMode.light;
      case 'dark':
        return UiThemeMode.dark;
      default:
        return UiThemeMode.system;
    }
  }

  String get label {
    switch (this) {
      case UiThemeMode.system:
        return '跟随系统';
      case UiThemeMode.light:
        return '浅色';
      case UiThemeMode.dark:
        return '深色';
    }
  }
}

enum UiDesignStyle {
  material,
  cupertino;

  String toJson() => name;

  static UiDesignStyle fromJson(dynamic raw) {
    switch (raw) {
      case 'cupertino':
        return UiDesignStyle.cupertino;
      default:
        return UiDesignStyle.material;
    }
  }

  String get label {
    switch (this) {
      case UiDesignStyle.material:
        return 'Material 3';
      case UiDesignStyle.cupertino:
        return 'Cupertino';
    }
  }
}

enum CbtTheme {
  theme1,
  theme2,
  theme3,
  theme4,
  theme5;

  String toJson() => name;

  static CbtTheme fromJson(dynamic raw) {
    return CbtTheme.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => CbtTheme.theme1,
    );
  }

  String get label {
    switch (this) {
      case CbtTheme.theme1:
        return '风格一（默认蓝）';
      case CbtTheme.theme2:
        return '风格二（护眼绿）';
      case CbtTheme.theme3:
        return '风格三（暖纸黄）';
      case CbtTheme.theme4:
        return '风格四（经典灰）';
      case CbtTheme.theme5:
        return '风格五（深色夜览）';
    }
  }
}

enum WrongRemovalRule {
  never,
  correctOnce,
  correctTwice,
  correctThreeTimes;

  String toJson() => name;

  static WrongRemovalRule fromJson(dynamic raw) {
    return WrongRemovalRule.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => WrongRemovalRule.never,
    );
  }

  String get label {
    switch (this) {
      case WrongRemovalRule.never:
        return '永不自动移除';
      case WrongRemovalRule.correctOnce:
        return '答对 1 次自动移除';
      case WrongRemovalRule.correctTwice:
        return '答对 2 次自动移除';
      case WrongRemovalRule.correctThreeTimes:
        return '答对 3 次自动移除';
    }
  }
}

enum SyncState {
  synced,
  pending,
  syncing,
  failed;

  static SyncState fromJson(dynamic raw) {
    return SyncState.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => SyncState.pending,
    );
  }
}

class PageResult<T> {
  const PageResult({
    required this.records,
    required this.total,
    required this.pageNum,
    required this.pageSize,
    required this.hasMore,
  });

  final List<T> records;
  final int total;
  final int pageNum;
  final int pageSize;
  final bool hasMore;

  factory PageResult.empty() =>
      const PageResult(records: [], total: 0, pageNum: 1, pageSize: 20, hasMore: false);

  factory PageResult.fromJson(
    Map<String, dynamic> json,
    T Function(Map<String, dynamic>) fromItem,
  ) {
    final rawList = (json['records'] as List<dynamic>? ?? const []);
    return PageResult<T>(
      records: rawList
          .whereType<Map>()
          .map((e) => fromItem(Map<String, dynamic>.from(e)))
          .toList(),
      total: (json['total'] as num?)?.toInt() ?? 0,
      pageNum: (json['pageNum'] as num?)?.toInt() ?? 1,
      pageSize: (json['pageSize'] as num?)?.toInt() ?? 20,
      hasMore: json['hasMore'] as bool? ?? false,
    );
  }
}

class SyncQueueSummary {
  const SyncQueueSummary({
    this.pendingCount = 0,
    this.failedCount = 0,
    this.isSyncing = false,
    this.lastSyncedAt,
    this.lastError,
  });

  final int pendingCount;
  final int failedCount;
  final bool isSyncing;
  final int? lastSyncedAt;
  final String? lastError;

  factory SyncQueueSummary.fromJson(Map<String, dynamic> json) => SyncQueueSummary(
        pendingCount: (json['pendingCount'] as num?)?.toInt() ?? 0,
        failedCount: (json['failedCount'] as num?)?.toInt() ?? 0,
        isSyncing: json['isSyncing'] as bool? ?? false,
        lastSyncedAt: (json['lastSyncedAt'] as num?)?.toInt(),
        lastError: json['lastError'] as String?,
      );

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is SyncQueueSummary &&
        other.pendingCount == pendingCount &&
        other.failedCount == failedCount &&
        other.isSyncing == isSyncing &&
        other.lastSyncedAt == lastSyncedAt &&
        other.lastError == lastError;
  }

  @override
  int get hashCode => Object.hash(
        pendingCount,
        failedCount,
        isSyncing,
        lastSyncedAt,
        lastError,
      );
}

class OfflineDraftItem {
  const OfflineDraftItem({
    required this.id,
    required this.paperId,
    required this.questionId,
    this.questionType,
    required this.answerPayload,
    required this.elapsedMs,
    required this.isFinalSubmit,
    required this.updatedAt,
    required this.syncState,
    required this.retryCount,
    this.lastError,
  });

  final int id;
  final String paperId;
  final String questionId;
  final String? questionType;
  final String answerPayload;
  final int elapsedMs;
  final bool isFinalSubmit;
  final int updatedAt;
  final SyncState syncState;
  final int retryCount;
  final String? lastError;

  factory OfflineDraftItem.fromJson(Map<String, dynamic> json) => OfflineDraftItem(
        id: (json['id'] as num?)?.toInt() ?? 0,
        paperId: json['paperId']?.toString() ?? '',
        questionId: json['questionId']?.toString() ?? '',
        questionType: json['questionType'] as String?,
        answerPayload: json['answerPayload']?.toString() ?? '',
        elapsedMs: (json['elapsedMs'] as num?)?.toInt() ?? 0,
        isFinalSubmit: json['isFinalSubmit'] as bool? ?? false,
        updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
        syncState: SyncState.fromJson(json['syncState']),
        retryCount: (json['retryCount'] as num?)?.toInt() ?? 0,
        lastError: json['lastError'] as String?,
      );
}

class AuthSessionInfo {
  const AuthSessionInfo({
    this.isAuthenticated = false,
    this.userId,
    this.nickname,
    this.avatarUrl,
    this.maskedPhone,
    this.businessType = BusinessType.fakao,
    this.deviceId,
  });

  final bool isAuthenticated;
  final String? userId;
  final String? nickname;
  final String? avatarUrl;
  final String? maskedPhone;
  final BusinessType businessType;
  final String? deviceId;

  factory AuthSessionInfo.fromJson(Map<String, dynamic> json) => AuthSessionInfo(
        isAuthenticated: json['isAuthenticated'] as bool? ?? false,
        userId: json['userId']?.toString(),
        nickname: json['nickname'] as String?,
        avatarUrl: json['avatarUrl'] as String?,
        maskedPhone: json['maskedPhone'] as String?,
        businessType: BusinessType.fromJson(json['businessType']),
        deviceId: json['deviceId'] as String?,
      );

  AuthSessionInfo copyWith({
    bool? isAuthenticated,
    String? userId,
    String? nickname,
    String? avatarUrl,
    String? maskedPhone,
    BusinessType? businessType,
    String? deviceId,
  }) {
    return AuthSessionInfo(
      isAuthenticated: isAuthenticated ?? this.isAuthenticated,
      userId: userId ?? this.userId,
      nickname: nickname ?? this.nickname,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      maskedPhone: maskedPhone ?? this.maskedPhone,
      businessType: businessType ?? this.businessType,
      deviceId: deviceId ?? this.deviceId,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AuthSessionInfo &&
        other.isAuthenticated == isAuthenticated &&
        other.userId == userId &&
        other.nickname == nickname &&
        other.avatarUrl == avatarUrl &&
        other.maskedPhone == maskedPhone &&
        other.businessType == businessType &&
        other.deviceId == deviceId;
  }

  @override
  int get hashCode => Object.hash(
        isAuthenticated,
        userId,
        nickname,
        avatarUrl,
        maskedPhone,
        businessType,
        deviceId,
      );
}

class QrCodePayload {
  const QrCodePayload({
    required this.qrKey,
    required this.qrContent,
    required this.expiresInSecs,
  });

  final String qrKey;
  final String qrContent;
  final int expiresInSecs;

  factory QrCodePayload.fromJson(Map<String, dynamic> json) => QrCodePayload(
        qrKey: json['qrKey']?.toString() ?? '',
        qrContent: json['qrContent']?.toString() ?? '',
        expiresInSecs: (json['expiresInSecs'] as num?)?.toInt() ?? 120,
      );
}

enum QrLoginPollStatus {
  waiting,
  scanned,
  confirmed,
  expired,
  cancelled;

  static QrLoginPollStatus fromJson(dynamic raw) {
    return QrLoginPollStatus.values.firstWhere(
      (e) => e.name == raw,
      orElse: () => QrLoginPollStatus.waiting,
    );
  }
}

class QrLoginPollResult {
  const QrLoginPollResult({
    required this.status,
    this.rawCode,
    this.message,
    this.session,
  });

  final QrLoginPollStatus status;
  final String? rawCode;
  final String? message;
  final AuthSessionInfo? session;

  factory QrLoginPollResult.fromJson(Map<String, dynamic> json) => QrLoginPollResult(
        status: QrLoginPollStatus.fromJson(json['status']),
        rawCode: json['rawCode']?.toString(),
        message: json['message'] as String?,
        session: json['session'] is Map
            ? AuthSessionInfo.fromJson(Map<String, dynamic>.from(json['session'] as Map))
            : null,
      );
}

class SmsLoginResult {
  const SmsLoginResult({
    this.success = false,
    this.riskControlRequired = false,
    this.captchaRegion,
    this.captchaSceneId,
    this.captchaPrefix,
    this.captchaUrl,
    this.captchaAppId,
    this.message,
    this.session,
  });

  final bool success;
  final bool riskControlRequired;
  final String? captchaRegion;
  final String? captchaSceneId;
  final String? captchaPrefix;
  final String? captchaUrl;
  final String? captchaAppId;
  final String? message;
  final AuthSessionInfo? session;

  factory SmsLoginResult.fromJson(Map<String, dynamic> json) => SmsLoginResult(
        success: json['success'] as bool? ?? false,
        riskControlRequired: json['riskControlRequired'] as bool? ?? false,
        captchaRegion: json['captchaRegion'] as String?,
        captchaSceneId: json['captchaSceneId'] as String?,
        captchaPrefix: json['captchaPrefix'] as String?,
        captchaUrl: json['captchaUrl'] as String?,
        captchaAppId: json['captchaAppId'] as String?,
        message: json['message'] as String?,
        session: json['session'] is Map
            ? AuthSessionInfo.fromJson(Map<String, dynamic>.from(json['session'] as Map))
            : null,
      );
}

class ClientPreferences {
  const ClientPreferences({
    this.uiThemeMode = UiThemeMode.system,
    this.uiDesignStyle = UiDesignStyle.material,
    this.sidebarCollapsed = false,
    this.cbtTheme = CbtTheme.theme1,
    this.fontScale = 1.0,
    this.defaultQuestionCount = 15,
    this.wrongRemovalRule = WrongRemovalRule.never,
    this.defaultBusinessType = BusinessType.fakao,
    this.lastRoute,
    this.autoSyncEnabled = true,
  });

  final UiThemeMode uiThemeMode;
  final UiDesignStyle uiDesignStyle;
  final bool sidebarCollapsed;
  final CbtTheme cbtTheme;
  final double fontScale;
  final int defaultQuestionCount;
  final WrongRemovalRule wrongRemovalRule;
  final BusinessType defaultBusinessType;
  final String? lastRoute;
  final bool autoSyncEnabled;

  factory ClientPreferences.fromJson(Map<String, dynamic> json) => ClientPreferences(
        uiThemeMode: UiThemeMode.fromJson(json['uiThemeMode']),
        uiDesignStyle: UiDesignStyle.fromJson(json['uiDesignStyle']),
        sidebarCollapsed: json['sidebarCollapsed'] as bool? ?? false,
        cbtTheme: CbtTheme.fromJson(json['cbtTheme']),
        fontScale: (json['fontScale'] as num?)?.toDouble() ?? 1.0,
        defaultQuestionCount: (json['defaultQuestionCount'] as num?)?.toInt() ?? 15,
        wrongRemovalRule: WrongRemovalRule.fromJson(json['wrongRemovalRule']),
        defaultBusinessType: BusinessType.fromJson(json['defaultBusinessType']),
        lastRoute: json['lastRoute'] as String?,
        autoSyncEnabled: json['autoSyncEnabled'] as bool? ?? true,
      );

  Map<String, dynamic> toJson() => {
        'uiThemeMode': uiThemeMode.toJson(),
        'uiDesignStyle': uiDesignStyle.toJson(),
        'sidebarCollapsed': sidebarCollapsed,
        'cbtTheme': cbtTheme.toJson(),
        'fontScale': fontScale,
        'defaultQuestionCount': defaultQuestionCount,
        'wrongRemovalRule': wrongRemovalRule.toJson(),
        'defaultBusinessType': defaultBusinessType.toJson(),
        'lastRoute': lastRoute,
        'autoSyncEnabled': autoSyncEnabled,
      };

  ClientPreferences copyWith({
    UiThemeMode? uiThemeMode,
    UiDesignStyle? uiDesignStyle,
    bool? sidebarCollapsed,
    CbtTheme? cbtTheme,
    double? fontScale,
    int? defaultQuestionCount,
    WrongRemovalRule? wrongRemovalRule,
    BusinessType? defaultBusinessType,
    String? lastRoute,
    bool? autoSyncEnabled,
  }) {
    return ClientPreferences(
      uiThemeMode: uiThemeMode ?? this.uiThemeMode,
      uiDesignStyle: uiDesignStyle ?? this.uiDesignStyle,
      sidebarCollapsed: sidebarCollapsed ?? this.sidebarCollapsed,
      cbtTheme: cbtTheme ?? this.cbtTheme,
      fontScale: fontScale ?? this.fontScale,
      defaultQuestionCount: defaultQuestionCount ?? this.defaultQuestionCount,
      wrongRemovalRule: wrongRemovalRule ?? this.wrongRemovalRule,
      defaultBusinessType: defaultBusinessType ?? this.defaultBusinessType,
      lastRoute: lastRoute ?? this.lastRoute,
      autoSyncEnabled: autoSyncEnabled ?? this.autoSyncEnabled,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ClientPreferences &&
        other.uiThemeMode == uiThemeMode &&
        other.uiDesignStyle == uiDesignStyle &&
        other.sidebarCollapsed == sidebarCollapsed &&
        other.cbtTheme == cbtTheme &&
        other.fontScale == fontScale &&
        other.defaultQuestionCount == defaultQuestionCount &&
        other.wrongRemovalRule == wrongRemovalRule &&
        other.defaultBusinessType == defaultBusinessType &&
        other.lastRoute == lastRoute &&
        other.autoSyncEnabled == autoSyncEnabled;
  }

  @override
  int get hashCode => Object.hash(
        uiThemeMode,
        uiDesignStyle,
        sidebarCollapsed,
        cbtTheme,
        fontScale,
        defaultQuestionCount,
        wrongRemovalRule,
        defaultBusinessType,
        lastRoute,
        autoSyncEnabled,
      );
}

class NavbarShortcutItem {
  const NavbarShortcutItem({
    required this.title,
    this.idx = 0,
    this.coverUrl,
    this.linkUrl = '',
    this.openBy,
  });

  final String title;
  final int idx;
  final String? coverUrl;
  final String linkUrl;
  final String? openBy;

  factory NavbarShortcutItem.fromJson(Map<String, dynamic> json) => NavbarShortcutItem(
        title: json['title']?.toString() ?? '',
        idx: (json['idx'] as num?)?.toInt() ?? 0,
        coverUrl: json['coverUrl'] as String?,
        linkUrl: json['linkUrl']?.toString() ?? '',
        openBy: json['openBy'] as String?,
      );
}

class NavbarExpressInfo {
  const NavbarExpressInfo({
    this.businessType = BusinessType.fakao,
    this.title = '',
    this.motto,
    this.frontColor,
    this.examDate,
    this.countdownDays,
    this.shortcuts = const [],
  });

  final BusinessType businessType;
  final String title;
  final String? motto;
  final String? frontColor;
  final String? examDate;
  final int? countdownDays;
  final List<NavbarShortcutItem> shortcuts;

  factory NavbarExpressInfo.fromJson(Map<String, dynamic> json) => NavbarExpressInfo(
        businessType: BusinessType.fromJson(json['businessType']),
        title: json['title']?.toString() ?? '',
        motto: json['motto'] as String?,
        frontColor: json['frontColor'] as String?,
        examDate: json['examDate'] as String?,
        countdownDays: (json['countdownDays'] as num?)?.toInt(),
        shortcuts: (json['shortcuts'] as List<dynamic>? ?? const [])
            .whereType<Map>()
            .map((e) => NavbarShortcutItem.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class ApiErrorDto implements Exception {
  const ApiErrorDto({
    required this.code,
    required this.message,
    this.sessionExpired = false,
    this.riskControlRequired = false,
    this.captchaRegion,
    this.captchaSceneId,
    this.captchaPrefix,
    this.captchaUrl,
  });

  final String code;
  final String message;
  final bool sessionExpired;
  final bool riskControlRequired;
  final String? captchaRegion;
  final String? captchaSceneId;
  final String? captchaPrefix;
  final String? captchaUrl;

  factory ApiErrorDto.fromJson(Map<String, dynamic> json) => ApiErrorDto(
        code: json['code']?.toString() ?? 'UNKNOWN_ERROR',
        message: json['message']?.toString() ?? '未知错误',
        sessionExpired: json['sessionExpired'] as bool? ?? false,
        riskControlRequired: json['riskControlRequired'] as bool? ?? false,
        captchaRegion: json['captchaRegion'] as String?,
        captchaSceneId: json['captchaSceneId'] as String?,
        captchaPrefix: json['captchaPrefix'] as String?,
        captchaUrl: json['captchaUrl'] as String?,
      );

  @override
  String toString() => '[$code] $message';
}

class CacheStats {
  const CacheStats({
    this.statuteVersion,
    this.statuteArticleCount = 0,
    this.cachedQuestionCount = 0,
    this.cachedWareCount = 0,
    this.dbSizeBytes = 0,
  });

  final String? statuteVersion;
  final int statuteArticleCount;
  final int cachedQuestionCount;
  final int cachedWareCount;
  final int dbSizeBytes;

  factory CacheStats.fromJson(Map<String, dynamic> json) => CacheStats(
        statuteVersion: json['statuteVersion'] as String?,
        statuteArticleCount: (json['statuteArticleCount'] as num?)?.toInt() ?? 0,
        cachedQuestionCount: (json['cachedQuestionCount'] as num?)?.toInt() ?? 0,
        cachedWareCount: (json['cachedWareCount'] as num?)?.toInt() ?? 0,
        dbSizeBytes: (json['dbSizeBytes'] as num?)?.toInt() ?? 0,
      );
}
