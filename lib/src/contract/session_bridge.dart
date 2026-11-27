import 'dart:convert';
import 'dart:math';

import 'contract_revision.dart';

/// The smallest source range understood by the session bridge.
///
/// Offsets use Dart string (UTF-16 code-unit) indices so the same range can be
/// applied without a parser or a filesystem. The MCP protocol adapter may add
/// line/column projections, but must retain these bounded offsets internally.
class SourceRange {
  const SourceRange({required this.start, required this.end})
    : assert(start >= 0),
      assert(end >= start);

  final int start;
  final int end;

  int get length => end - start;

  Map<String, Object> toJson() => <String, Object>{'start': start, 'end': end};
}

class DocumentDiagnostic {
  const DocumentDiagnostic({
    required this.code,
    required this.message,
    required this.severity,
    this.range,
    this.phase,
    this.path,
    this.origin,
    this.sourceRevision,
  });

  final String code;
  final String message;
  final DiagnosticSeverity severity;
  final SourceRange? range;
  final String? phase;
  final String? path;
  final String? origin;
  final String? sourceRevision;

  Map<String, Object?> toJson() => <String, Object?>{
    'code': code,
    'message': message,
    'severity': severity.name,
    'range': range?.toJson(),
    if (phase != null) 'phase': phase!,
    if (path != null) 'path': path!,
    if (origin != null) 'origin': origin!,
    if (sourceRevision != null) 'sourceRevision': sourceRevision!,
  };
}

enum DiagnosticSeverity { error, warning, info }

enum DocumentationSource { spec, website, example }

extension DocumentationSourceJson on DocumentationSource {
  String get wireValue {
    switch (this) {
      case DocumentationSource.spec:
        return 'spec';
      case DocumentationSource.website:
        return 'website';
      case DocumentationSource.example:
        return 'example';
    }
  }
}

/// Provenance attached to every future spec/example resource result.
class DocumentationProvenance {
  const DocumentationProvenance({
    required this.source,
    required this.sourceUrl,
    required this.specVersion,
    required this.revision,
    this.fetchedAt,
  });

  final DocumentationSource source;
  final String sourceUrl;
  final String specVersion;
  final String revision;
  final DateTime? fetchedAt;

  /// Website content may explain a rule, but never becomes the norm.
  bool get isNormative => source == DocumentationSource.spec;

  Map<String, Object?> toJson() => <String, Object?>{
    'source': source.wireValue,
    'sourceUrl': sourceUrl,
    'specVersion': specVersion,
    'revision': revision,
    'fetchedAt': fetchedAt?.toUtc().toIso8601String(),
  };
}

class DocumentationResult {
  const DocumentationResult({
    required this.title,
    required this.content,
    required this.provenance,
  });

  final String title;
  final String content;
  final DocumentationProvenance provenance;

  DocumentationSource get source => provenance.source;
  String get sourceUrl => provenance.sourceUrl;
  String get specVersion => provenance.specVersion;
  String get revision => provenance.revision;

  Map<String, Object?> toJson() => <String, Object?>{
    'title': title,
    'content': content,
    'provenance': provenance.toJson(),
  };
}

/// A read-only view of the one document that a desktop bridge exposes.
class ActiveDocumentSnapshot {
  const ActiveDocumentSnapshot({
    required this.documentId,
    required this.name,
    required this.source,
    required this.revision,
    required this.dirty,
    this.path,
    this.diagnostics = const <DocumentDiagnostic>[],
  }) : assert(documentId != ''),
       assert(revision >= 0);

  final String documentId;
  final String name;
  final String? path;
  final String source;
  final int revision;
  final bool dirty;
  final List<DocumentDiagnostic> diagnostics;

  Map<String, Object?> toJson() => <String, Object?>{
    'documentId': documentId,
    'name': name,
    'path': path,
    'source': source,
    'revision': revision,
    'dirty': dirty,
    'diagnostics': diagnostics.map((item) => item.toJson()).toList(),
  };
}

class DocumentEdit {
  const DocumentEdit({required this.range, required this.replacement});

  final SourceRange range;
  final String replacement;

  Map<String, Object> toJson() => <String, Object>{
    'range': range.toJson(),
    'replacement': replacement,
  };
}

/// Limits prevent an agent call from becoming an unbounded document write.
class DocumentEditBounds {
  const DocumentEditBounds._();

  static const int maxEdits = 64;
  static const int maxReplacementCodeUnits = 16 * 1024;
  static const int maxTotalReplacementCodeUnits = 64 * 1024;
  static const int maxSourceCodeUnits = 1024 * 1024;
  static const int maxSummaryCodeUnits = 400;
  static const int maxRationaleCodeUnits = 2 * 1024;
}

class DocumentEditProposal {
  const DocumentEditProposal({
    required this.baseDocumentId,
    required this.baseRevision,
    required this.edits,
    required this.summary,
    this.rationale,
  }) : assert(baseDocumentId != ''),
       assert(baseRevision >= 0),
       assert(edits.length > 0),
       assert(summary != '');

  final String baseDocumentId;
  final int baseRevision;
  final List<DocumentEdit> edits;
  final String summary;
  final String? rationale;

  Map<String, Object?> toJson() => <String, Object?>{
    'baseDocumentId': baseDocumentId,
    'baseRevision': baseRevision,
    'edits': edits.map((item) => item.toJson()).toList(),
    'summary': summary,
    'rationale': rationale,
  };

  /// Returns all guard failures without touching the active document.
  List<String> validateAgainst(ActiveDocumentSnapshot snapshot) {
    final errors = <String>[];
    if (baseDocumentId != snapshot.documentId) {
      errors.add('baseDocumentId does not identify the active document');
    }
    if (baseRevision != snapshot.revision) {
      errors.add('baseRevision is stale');
    }
    if (snapshot.source.length > DocumentEditBounds.maxSourceCodeUnits) {
      errors.add('active source exceeds the MCP edit size bound');
    }
    if (edits.isEmpty) errors.add('at least one edit is required');
    if (edits.length > DocumentEditBounds.maxEdits) {
      errors.add('too many edits');
    }
    if (summary.isEmpty ||
        summary.length > DocumentEditBounds.maxSummaryCodeUnits) {
      errors.add('summary is empty or exceeds its size bound');
    }
    if (rationale != null &&
        rationale!.length > DocumentEditBounds.maxRationaleCodeUnits) {
      errors.add('rationale exceeds its size bound');
    }

    var totalReplacementLength = 0;
    final sorted = List<DocumentEdit>.of(edits)
      ..sort((a, b) => a.range.start.compareTo(b.range.start));
    SourceRange? previous;
    for (final edit in sorted) {
      final range = edit.range;
      if (range.start < 0 ||
          range.end < range.start ||
          range.end > snapshot.source.length) {
        errors.add('edit range is outside the active source');
      }
      if (previous != null && range.start < previous.end) {
        errors.add('edit ranges overlap');
      }
      previous = range;
      if (edit.replacement.length >
          DocumentEditBounds.maxReplacementCodeUnits) {
        errors.add('replacement exceeds its size bound');
      }
      totalReplacementLength += edit.replacement.length;
    }
    if (totalReplacementLength >
        DocumentEditBounds.maxTotalReplacementCodeUnits) {
      errors.add('total replacement exceeds its size bound');
    }
    return List<String>.unmodifiable(errors);
  }

  /// Applies only a proposal that has already passed [validateAgainst].
  String applyTo(ActiveDocumentSnapshot snapshot) {
    final errors = validateAgainst(snapshot);
    if (errors.isNotEmpty) {
      throw ArgumentError(
        'Cannot apply invalid proposal: ${errors.join('; ')}',
      );
    }
    final sorted = List<DocumentEdit>.of(edits)
      ..sort((a, b) => b.range.start.compareTo(a.range.start));
    var result = snapshot.source;
    for (final edit in sorted) {
      result = result.replaceRange(
        edit.range.start,
        edit.range.end,
        edit.replacement,
      );
    }
    return result;
  }
}

/// Outcome of a document proposal.
///
/// `noOp` is deliberately distinct from `applied`: the proposal was valid and
/// already describes the current source, so the host must not create an undo
/// entry or advance the document revision.
enum DocumentEditStatus {
  review,
  applied,
  noOp,
  stale,
  rejected,
  failed,
  cancelled,
}

extension DocumentEditStatusJson on DocumentEditStatus {
  String get wireValue => this == DocumentEditStatus.noOp ? 'no-op' : name;
}

/// Cooperative cancellation boundary for one in-flight MCP request.
///
/// Hosts must check this token before committing a mutation. Cancellation is
/// deliberately cooperative so the pure-Dart contract remains independent of
/// sockets, isolates, and Flutter lifecycle objects.
class McpCancellationToken {
  bool _cancelled = false;
  String _reason = 'Request cancelled';

  bool get isCancelled => _cancelled;
  String get reason => _reason;

  void cancel([String reason = 'Request cancelled']) {
    _cancelled = true;
    if (reason.isNotEmpty) _reason = reason;
  }

  void throwIfCancelled() {
    if (_cancelled) throw McpRequestCancelledException(_reason);
  }
}

class McpRequestCancelledException implements Exception {
  const McpRequestCancelledException(this.message);

  final String message;

  @override
  String toString() => 'McpRequestCancelledException: $message';
}

class DocumentEditResult {
  const DocumentEditResult({
    required this.status,
    this.proposal,
    this.newRevision,
    this.message,
    this.snapshot,
    this.diagnostics = const <DocumentDiagnostic>[],
  });

  const DocumentEditResult.review({
    required DocumentEditProposal proposal,
    required ActiveDocumentSnapshot snapshot,
    List<DocumentDiagnostic> diagnostics = const <DocumentDiagnostic>[],
  }) : this(
         status: DocumentEditStatus.review,
         proposal: proposal,
         snapshot: snapshot,
         diagnostics: diagnostics,
       );

  const DocumentEditResult.applied({
    required int newRevision,
    ActiveDocumentSnapshot? snapshot,
    List<DocumentDiagnostic> diagnostics = const <DocumentDiagnostic>[],
  }) : this(
         status: DocumentEditStatus.applied,
         newRevision: newRevision,
         snapshot: snapshot,
         diagnostics: diagnostics,
       );

  const DocumentEditResult.noOp({
    ActiveDocumentSnapshot? snapshot,
    List<DocumentDiagnostic> diagnostics = const <DocumentDiagnostic>[],
  }) : this(
         status: DocumentEditStatus.noOp,
         snapshot: snapshot,
         diagnostics: diagnostics,
       );

  const DocumentEditResult.stale({
    String? message,
    List<DocumentDiagnostic> diagnostics = const <DocumentDiagnostic>[],
  }) : this(
         status: DocumentEditStatus.stale,
         message: message,
         diagnostics: diagnostics,
       );

  const DocumentEditResult.rejected({
    String? message,
    List<DocumentDiagnostic> diagnostics = const <DocumentDiagnostic>[],
  }) : this(
         status: DocumentEditStatus.rejected,
         message: message,
         diagnostics: diagnostics,
       );

  const DocumentEditResult.failed({
    String? message,
    List<DocumentDiagnostic> diagnostics = const <DocumentDiagnostic>[],
  }) : this(
         status: DocumentEditStatus.failed,
         message: message,
         diagnostics: diagnostics,
       );

  const DocumentEditResult.cancelled({
    String? message,
    List<DocumentDiagnostic> diagnostics = const <DocumentDiagnostic>[],
  }) : this(
         status: DocumentEditStatus.cancelled,
         message: message,
         diagnostics: diagnostics,
       );

  final DocumentEditStatus status;
  final DocumentEditProposal? proposal;
  final int? newRevision;
  final String? message;
  final ActiveDocumentSnapshot? snapshot;
  final List<DocumentDiagnostic> diagnostics;

  Map<String, Object?> toJson() => <String, Object?>{
    'status': status.wireValue,
    'proposal': proposal?.toJson(),
    'newRevision': newRevision,
    'message': message,
    'snapshot': snapshot?.toJson(),
    'diagnostics': diagnostics.map((item) => item.toJson()).toList(),
  };
}

/// Protocol-independent bridge owned by the host integration, not by widgets.
abstract interface class RelGeoAgentBridge {
  Future<ActiveDocumentSnapshot?> getActiveDocument();

  Future<List<DocumentDiagnostic>> getDiagnostics();

  Future<DocumentEditResult> applyDocumentEdit(DocumentEditProposal proposal);

  /// Applies an edit only if [cancellation] is still live at the host's
  /// commit boundary. Hosts with a synchronous editor transaction should
  /// override this method and check immediately before the setter/transaction.
  Future<DocumentEditResult> applyDocumentEditGuarded(
    DocumentEditProposal proposal,
    McpCancellationToken cancellation,
  ) async {
    cancellation.throwIfCancelled();
    final result = await applyDocumentEdit(proposal);
    if (cancellation.isCancelled) {
      return DocumentEditResult.cancelled(message: cancellation.reason);
    }
    return result;
  }

  /// Reviews a proposal without mutating the active document.
  Future<DocumentEditResult> reviewDocumentEdit(
    DocumentEditProposal proposal,
  ) async {
    final snapshot = await getActiveDocument();
    if (snapshot == null) {
      return const DocumentEditResult.failed(
        message: 'No active document session is connected',
      );
    }
    final validation = proposal.validateAgainst(snapshot);
    final stale = validation.any(
      (error) =>
          error == 'baseDocumentId does not identify the active document' ||
          error == 'baseRevision is stale',
    );
    if (stale) {
      return DocumentEditResult.stale(message: validation.join('; '));
    }
    if (validation.isNotEmpty) {
      return DocumentEditResult.rejected(message: validation.join('; '));
    }
    return DocumentEditResult.review(proposal: proposal, snapshot: snapshot);
  }
}

enum McpPermission { readOnly, readWrite }

class McpSessionToken {
  const McpSessionToken({
    required this.value,
    required this.permission,
    required this.issuedAt,
    required this.expiresAt,
  });

  final String value;
  final McpPermission permission;
  final DateTime issuedAt;
  final DateTime expiresAt;

  bool isExpired(DateTime now) => !now.isBefore(expiresAt);
}

/// In-memory lifecycle model for one local MCP server instance.
///
/// The server must discard this store when it stops. Tokens are opaque to the
/// protocol adapter and are never persisted to a document or preferences.
class McpSessionTokenStore {
  McpSessionTokenStore({Random? random}) : _random = random ?? Random.secure();

  final Random _random;
  final Map<String, McpSessionToken> _tokens = <String, McpSessionToken>{};

  McpSessionToken issue({
    required McpPermission permission,
    Duration ttl = const Duration(minutes: 30),
    DateTime? now,
  }) {
    final issuedAt = now ?? DateTime.now().toUtc();
    if (ttl <= Duration.zero) throw ArgumentError.value(ttl, 'ttl');
    final value = _newValue();
    final token = McpSessionToken(
      value: value,
      permission: permission,
      issuedAt: issuedAt,
      expiresAt: issuedAt.add(ttl),
    );
    _tokens[value] = token;
    return token;
  }

  McpSessionToken? validate(
    String value, {
    required McpPermission requiredPermission,
    DateTime? now,
  }) {
    final token = _tokens[value];
    if (token == null) return null;
    final current = now ?? DateTime.now().toUtc();
    if (token.isExpired(current)) {
      _tokens.remove(value);
      return null;
    }
    if (requiredPermission == McpPermission.readWrite &&
        token.permission != McpPermission.readWrite) {
      return null;
    }
    return token;
  }

  bool revoke(String value) => _tokens.remove(value) != null;

  void revokeAll() => _tokens.clear();

  String _newValue() {
    final bytes = List<int>.generate(32, (_) => _random.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }
}

/// Security defaults for the desktop-connected server.
class McpSecurityPolicy {
  const McpSecurityPolicy({
    this.enabled = false,
    this.bindAddress = '127.0.0.1',
    this.allowRemoteClients = false,
    this.allowFilesystemWrites = false,
    this.allowAutosave = false,
  });

  final bool enabled;
  final String bindAddress;
  final bool allowRemoteClients;
  final bool allowFilesystemWrites;
  final bool allowAutosave;

  bool acceptsConnectionFrom(String address) =>
      !allowRemoteClients &&
      bindAddress == '127.0.0.1' &&
      address == '127.0.0.1';

  List<String> validate() {
    final errors = <String>[];
    if (bindAddress != '127.0.0.1') {
      errors.add('desktop MCP must bind to 127.0.0.1');
    }
    if (allowRemoteClients) errors.add('remote MCP is out of scope for MVP');
    if (allowFilesystemWrites) {
      errors.add('arbitrary filesystem writes are out of scope for MVP');
    }
    if (allowAutosave) errors.add('MCP direct apply must not autosave');
    return List<String>.unmodifiable(errors);
  }
}

/// Lifecycle and authorization boundary for one embedded local server.
///
/// Flutter owns the user-facing enable/disable control and supplies a policy
/// with [McpSecurityPolicy.enabled] set explicitly. This class keeps token
/// lifetime and per-call permission checks inside the pure-Dart boundary.
class McpServerSession {
  McpServerSession({
    McpSecurityPolicy policy = const McpSecurityPolicy(),
    McpSessionTokenStore? tokens,
  }) : policy = policy,
       tokens = tokens ?? McpSessionTokenStore();

  final McpSecurityPolicy policy;
  final McpSessionTokenStore tokens;
  bool _running = false;

  bool get isRunning => _running;

  McpServerStatus status({
    String? endpoint,
    int connectedClients = 0,
    int activeRequests = 0,
    McpPermission? permission,
  }) {
    if (connectedClients < 0) {
      throw ArgumentError.value(connectedClients, 'connectedClients');
    }
    if (activeRequests < 0) {
      throw ArgumentError.value(activeRequests, 'activeRequests');
    }
    return McpServerStatus(
      running: _running,
      endpoint: endpoint,
      connectedClients: connectedClients,
      activeRequests: activeRequests,
      permission: permission,
    );
  }

  void start() {
    if (_running) return;
    if (!policy.enabled) {
      throw StateError('MCP server is disabled until explicitly enabled');
    }
    final errors = policy.validate();
    if (errors.isNotEmpty) {
      throw StateError(errors.join('; '));
    }
    _running = true;
  }

  void stop() {
    tokens.revokeAll();
    _running = false;
  }

  McpSessionToken issueToken({
    required McpPermission permission,
    Duration ttl = const Duration(minutes: 30),
    DateTime? now,
  }) {
    if (!_running) throw StateError('MCP server is not running');
    return tokens.issue(permission: permission, ttl: ttl, now: now);
  }

  McpSessionToken? authorize(
    String value, {
    required McpPermission requiredPermission,
    DateTime? now,
  }) {
    if (!_running) return null;
    return tokens.validate(
      value,
      requiredPermission: requiredPermission,
      now: now,
    );
  }
}

/// Host status is safe to expose in a UI or capability response. It never
/// serializes the bearer token itself.
class McpServerStatus {
  const McpServerStatus({
    required this.running,
    required this.connectedClients,
    this.activeRequests = 0,
    this.endpoint,
    this.permission,
    this.contractRevision = relGeoMcpContractRevision,
  }) : assert(connectedClients >= 0),
       assert(activeRequests >= 0);

  final bool running;
  final String? endpoint;
  final int connectedClients;

  /// Number of currently authorized HTTP requests.
  ///
  /// This is deliberately separate from [connectedClients]: the embedded
  /// HTTP host cannot infer durable client identity from bearer requests.
  final int activeRequests;
  final McpPermission? permission;
  final String contractRevision;

  Map<String, Object?> toJson() => <String, Object?>{
    'running': running,
    'endpoint': endpoint,
    'connectedClients': connectedClients,
    'activeRequests': activeRequests,
    'contractRevision': contractRevision,
    if (permission != null) 'permission': permission!.name,
    'token': '<redacted>',
  };
}
