import 'session_bridge.dart';

/// The version of the RelGeo language contract used by the MVP tools.
const relGeoMvpSpecVersion = '0.5';

/// The compatibility line shared with Core, Language Service, and the host.
const relGeoCompatibilityLine = relGeoMvpSpecVersion;

/// Legacy versions accepted by Core, but not represented by the pinned MCP
/// retrieval snapshot. MCP tool calls therefore require the active snapshot.
const relGeoSupportedLegacySpecVersions = <String>['0.4'];
const relGeoRegressionOnlySpecVersions = <String>['0.1', '0.2', '0.3'];
const relGeoLanguageServiceProtocolVersion = '0.2';
const relGeoPositionEncoding = 'utf-16';
const relGeoUnsupportedSpecVersionCode = 'UNSUPPORTED_SPEC_VERSION';

enum McpSpecVersionSupport {
  active,
  supportedLegacy,
  regressionOnly,
  unsupported,
}

McpSpecVersionSupport classifyMcpSpecVersion(String version) {
  if (version == relGeoCompatibilityLine) {
    return McpSpecVersionSupport.active;
  }
  if (relGeoSupportedLegacySpecVersions.contains(version)) {
    return McpSpecVersionSupport.supportedLegacy;
  }
  if (relGeoRegressionOnlySpecVersions.contains(version)) {
    return McpSpecVersionSupport.regressionOnly;
  }
  return McpSpecVersionSupport.unsupported;
}

/// Stable error categories emitted by the MCP adapter.
enum McpErrorCategory {
  invalidRequest,
  unsupportedProtocolVersion,
  unsupportedSpecVersion,
  notInitialized,
  noSession,
  unavailable,
  notFound,
  ownerContract,
  ownerFailure,
  ownerBounds,
  cancelled,
  stale,
  internal,
}

extension McpErrorCategoryJson on McpErrorCategory {
  String get wireValue {
    switch (this) {
      case McpErrorCategory.invalidRequest:
        return 'invalid-request';
      case McpErrorCategory.unsupportedProtocolVersion:
        return 'unsupported-protocol-version';
      case McpErrorCategory.unsupportedSpecVersion:
        return 'unsupported-spec-version';
      case McpErrorCategory.notInitialized:
        return 'not-initialized';
      case McpErrorCategory.noSession:
        return 'no-session';
      case McpErrorCategory.unavailable:
        return 'unavailable';
      case McpErrorCategory.notFound:
        return 'not-found';
      case McpErrorCategory.ownerContract:
        return 'owner-contract';
      case McpErrorCategory.ownerFailure:
        return 'owner-failure';
      case McpErrorCategory.ownerBounds:
        return 'owner-bounds';
      case McpErrorCategory.cancelled:
        return 'cancelled';
      case McpErrorCategory.stale:
        return 'stale';
      case McpErrorCategory.internal:
        return 'internal';
    }
  }
}

/// Shared response/input bounds for read-only executors.
class McpReadOnlyBounds {
  const McpReadOnlyBounds._();

  static const int maxSourceCodeUnits = 1024 * 1024;
  static const int maxDiagnosticCount = 100;
  static const int maxExampleSourceCodeUnits = 64 * 1024;
  static const int maxCompletionLabelCodeUnits = 512;
  static const int maxCompletionInsertTextCodeUnits = 8 * 1024;
  static const int maxCompletionDocumentationCodeUnits = 64 * 1024;
  static const int maxRenderedCodeUnits = 4 * 1024 * 1024;
}

/// A source range expressed in the line/character coordinate system used by
/// language-service consumers. It is deliberately separate from [SourceRange],
/// whose offsets are UTF-16 code-unit offsets for document edits.
class TextPosition {
  const TextPosition({required this.line, required this.character})
    : assert(line >= 0),
      assert(character >= 0);

  final int line;
  final int character;

  Map<String, Object> toJson() => <String, Object>{
    'line': line,
    'character': character,
  };
}

class TextRange {
  const TextRange({required this.start, required this.end});

  final TextPosition start;
  final TextPosition end;

  Map<String, Object> toJson() => <String, Object>{
    'start': start.toJson(),
    'end': end.toJson(),
  };
}

/// Identifies which kind of source a tool is operating on. This prevents an
/// adapter from silently presenting a generated proposal as the active source.
enum SourceArtifactKind { input, proposal, activeDocument }

enum McpValidationTarget { structural, semantic, resolveReady }

extension McpValidationTargetJson on McpValidationTarget {
  String get wireValue {
    switch (this) {
      case McpValidationTarget.structural:
        return 'structural';
      case McpValidationTarget.semantic:
        return 'semantic';
      case McpValidationTarget.resolveReady:
        return 'resolve-ready';
    }
  }
}

/// The provenance of a result or diagnostic. Only [spec] is normative.
enum McpProvenanceSource {
  spec,
  website,
  example,
  languageService,
  core,
  renderer,
  activeDocument,
}

extension McpProvenanceSourceJson on McpProvenanceSource {
  /// Canonical provenance vocabulary shared with Language Service results.
  String get wireValue {
    switch (this) {
      case McpProvenanceSource.spec:
        return 'spec';
      case McpProvenanceSource.website:
        return 'website';
      case McpProvenanceSource.example:
        return 'example';
      case McpProvenanceSource.languageService:
        return 'language-service';
      case McpProvenanceSource.core:
        return 'core';
      case McpProvenanceSource.renderer:
        return 'renderer';
      case McpProvenanceSource.activeDocument:
        return 'document';
    }
  }
}

class McpProvenance {
  const McpProvenance({
    required this.source,
    required this.sourceUrl,
    required this.specVersion,
    required this.revision,
    this.digest,
    this.fetchedAt,
    this.expiresAt,
  });

  final McpProvenanceSource source;
  final String sourceUrl;
  final String specVersion;
  final String revision;
  final String? digest;
  final DateTime? fetchedAt;
  final DateTime? expiresAt;

  bool get isNormative => source == McpProvenanceSource.spec;

  Map<String, Object> toJson() => <String, Object>{
    'source': source.wireValue,
    'sourceUrl': sourceUrl,
    'specVersion': specVersion,
    'revision': revision,
    'normative': isNormative,
    if (digest != null) 'digest': digest!,
    if (fetchedAt != null) 'fetchedAt': fetchedAt!.toUtc().toIso8601String(),
    if (expiresAt != null) 'expiresAt': expiresAt!.toUtc().toIso8601String(),
  };
}

/// Identity attached to a cached or fallback resource.
///
/// The identity is intentionally content-oriented: a caller can reject a
/// resource without trusting the cache key or a local path. A fallback is
/// still explicit and never masquerades as the requested revision.
class McpResourceCacheIdentity {
  const McpResourceCacheIdentity({
    required this.specVersion,
    required this.revision,
    required this.digest,
    required this.state,
    required this.fetchedAt,
    required this.expiresAt,
  }) : assert(specVersion != ''),
       assert(revision != ''),
       assert(digest != ''),
       assert(state != '');

  final String specVersion;
  final String revision;
  final String digest;
  final String state;
  final DateTime fetchedAt;
  final DateTime expiresAt;

  bool isFreshAt(DateTime now) => now.isBefore(expiresAt);

  Map<String, Object> toJson() => <String, Object>{
    'specVersion': specVersion,
    'revision': revision,
    'digest': digest,
    'state': state,
    'fetchedAt': fetchedAt.toUtc().toIso8601String(),
    'expiresAt': expiresAt.toUtc().toIso8601String(),
  };
}

/// Stable document/request identity shared by editor-facing MCP results.
///
/// The identity is optional on legacy tool calls, but when supplied it must
/// be echoed by the adapter so hosts can discard a response that belongs to a
/// different document version or request.
class McpLanguageServiceIdentity {
  const McpLanguageServiceIdentity({
    required this.documentId,
    required this.version,
    required this.requestId,
    required this.specVersion,
    this.sourceRevision,
    this.protocolVersion = relGeoLanguageServiceProtocolVersion,
    this.positionEncoding = relGeoPositionEncoding,
  }) : assert(documentId != ''),
       assert(version >= 0),
       assert(requestId != ''),
       assert(specVersion != ''),
       assert(sourceRevision == null || sourceRevision != ''),
       assert(protocolVersion != ''),
       assert(positionEncoding != '');

  final String documentId;
  final int version;
  final String requestId;
  final String specVersion;
  final String? sourceRevision;
  final String protocolVersion;
  final String positionEncoding;

  Map<String, Object> toJson() => <String, Object>{
    'protocolVersion': protocolVersion,
    'documentId': documentId,
    'version': version,
    'requestId': requestId,
    'specVersion': specVersion,
    'positionEncoding': positionEncoding,
    if (sourceRevision != null) 'sourceRevision': sourceRevision!,
  };
}

/// Shared context that an adapter can pass across document, language-service,
/// core, and renderer owners without dropping request identity.
class McpSharedAuthoringContext {
  const McpSharedAuthoringContext({
    required this.identity,
    required this.sourceKind,
  });

  final McpLanguageServiceIdentity identity;
  final SourceArtifactKind sourceKind;

  Map<String, Object> toJson() => <String, Object>{
    'identity': identity.toJson(),
    'sourceKind': sourceKind.name,
  };

  bool matches(McpSharedAuthoringContext other) =>
      sourceKind == other.sourceKind &&
      identity.documentId == other.identity.documentId &&
      identity.version == other.identity.version &&
      identity.requestId == other.identity.requestId &&
      identity.specVersion == other.identity.specVersion &&
      identity.sourceRevision == other.identity.sourceRevision;
}

/// Transport-neutral profile metadata. Concrete servers may implement either
/// profile, but must not silently turn the loopback-only profile into remote
/// exposure.
enum McpTransportProfile { stdio, streamableHttpLoopback }

extension McpTransportProfileJson on McpTransportProfile {
  String get wireValue {
    switch (this) {
      case McpTransportProfile.stdio:
        return 'stdio';
      case McpTransportProfile.streamableHttpLoopback:
        return 'streamable-http-loopback';
    }
  }
}

class McpTransportContract {
  const McpTransportContract({
    required this.profile,
    this.protocolVersion = '2025-11-25',
    this.allowRemoteClients = false,
  });

  final McpTransportProfile profile;
  final String protocolVersion;
  final bool allowRemoteClients;

  List<String> validate() {
    final errors = <String>[];
    if (protocolVersion.isEmpty) errors.add('protocolVersion is required');
    if (profile == McpTransportProfile.streamableHttpLoopback &&
        allowRemoteClients) {
      errors.add('loopback HTTP transport cannot allow remote clients');
    }
    return List<String>.unmodifiable(errors);
  }

  Map<String, Object> toJson() => <String, Object>{
    'profile': profile.wireValue,
    'protocolVersion': protocolVersion,
    'allowRemoteClients': allowRemoteClients,
  };
}

/// Status written by a Markdown spec document. The status is intentionally
/// separate from [McpProvenanceSource]: an informative index is still sourced
/// from `spec`, but it is not a normative language rule.
enum SpecDocumentStatus { normative, informative, implementationNote }

extension SpecDocumentStatusJson on SpecDocumentStatus {
  String get wireValue {
    switch (this) {
      case SpecDocumentStatus.normative:
        return 'normative';
      case SpecDocumentStatus.informative:
        return 'informative';
      case SpecDocumentStatus.implementationNote:
        return 'implementation-note';
    }
  }

  bool get isNormative => this == SpecDocumentStatus.normative;
}

/// Version identity for one complete, offline spec snapshot.
class SpecSnapshotMetadata {
  const SpecSnapshotMetadata({
    required this.specVersion,
    required this.revision,
    required this.digest,
    required this.sourceUrl,
    required this.fileCount,
    this.digestAlgorithm = 'sha256',
  }) : assert(specVersion != ''),
       assert(revision != ''),
       assert(digest != ''),
       assert(sourceUrl != ''),
       assert(fileCount >= 0),
       assert(digestAlgorithm != '');

  final String specVersion;
  final String revision;
  final String digest;
  final String digestAlgorithm;
  final String sourceUrl;
  final int fileCount;

  Map<String, Object> toJson() => <String, Object>{
    'specVersion': specVersion,
    'revision': revision,
    'digest': digest,
    'digestAlgorithm': digestAlgorithm,
    'sourceUrl': sourceUrl,
    'fileCount': fileCount,
  };
}

/// Stable identity of a Markdown heading within the `spec/id/` snapshot.
///
/// The value is relative to `spec/id/` and is independent of snapshot
/// revision/digest, so links remain stable when a new snapshot is published.
/// Anchors are generated once from the normalized Markdown heading and then
/// treated as data; retrieval must not silently change them between revisions.
class SpecSectionId {
  const SpecSectionId({required this.relativePath, required this.anchor})
    : assert(relativePath != ''),
      assert(anchor != '');

  factory SpecSectionId.parse(String value) {
    final separator = value.indexOf('#');
    if (separator <= 0 || separator == value.length - 1) {
      throw FormatException('Invalid spec section ID', value);
    }
    final relativePath = value.substring(0, separator);
    final anchor = value.substring(separator + 1);
    if (relativePath.startsWith('/') ||
        !relativePath.endsWith('.md') ||
        relativePath.contains('\\') ||
        relativePath.split('/').contains('..') ||
        relativePath.split('/').contains('.') ||
        anchor.contains('/') ||
        anchor.contains('#') ||
        anchor.contains(' ')) {
      throw FormatException('Invalid spec section ID', value);
    }
    final id = SpecSectionId(relativePath: relativePath, anchor: anchor);
    return id;
  }

  final String relativePath;
  final String anchor;

  String get value => '$relativePath#$anchor';

  @override
  String toString() => value;

  @override
  bool operator ==(Object other) =>
      other is SpecSectionId &&
      other.relativePath == relativePath &&
      other.anchor == anchor;

  @override
  int get hashCode => Object.hash(relativePath, anchor);
}

/// Provenance for a section or search match from the pinned Markdown snapshot.
class SpecProvenance {
  const SpecProvenance({
    required this.status,
    required this.sourceUrl,
    required this.specVersion,
    required this.revision,
    required this.digest,
  }) : assert(sourceUrl != ''),
       assert(specVersion != ''),
       assert(revision != ''),
       assert(digest != '');

  final SpecDocumentStatus status;
  final String sourceUrl;
  final String specVersion;
  final String revision;
  final String digest;

  bool get isNormative => status.isNormative;

  Map<String, Object> toJson() => <String, Object>{
    'source': McpProvenanceSource.spec.name,
    'sourceUrl': sourceUrl,
    'specVersion': specVersion,
    'revision': revision,
    'digest': digest,
    'normative': isNormative,
    'status': status.wireValue,
  };
}

class SpecSection {
  const SpecSection({
    required this.id,
    required this.title,
    required this.parentHeadings,
    required this.content,
    required this.provenance,
  }) : assert(title != ''),
       assert(content != '');

  final SpecSectionId id;
  final String title;
  final List<String> parentHeadings;
  final String content;
  final SpecProvenance provenance;

  Map<String, Object> toJson() => <String, Object>{
    'sectionId': id.value,
    'relativePath': id.relativePath,
    'anchor': id.anchor,
    'title': title,
    'parentHeadings': parentHeadings,
    'content': content,
    'provenance': provenance.toJson(),
  };
}

class SearchSpecInput {
  const SearchSpecInput({
    required this.query,
    this.specVersion = relGeoMvpSpecVersion,
    this.maxResults = 8,
  }) : assert(query != ''),
       assert(specVersion != ''),
       assert(query.length <= 512),
       assert(maxResults >= 1 && maxResults <= 32);

  final String query;
  final String specVersion;
  final int maxResults;

  Map<String, Object> toJson() => <String, Object>{
    'query': query,
    'specVersion': specVersion,
    'maxResults': maxResults,
  };
}

class SearchSpecMatch {
  const SearchSpecMatch({
    required this.sectionId,
    required this.title,
    required this.parentHeadings,
    required this.snippet,
    required this.score,
    required this.provenance,
  }) : assert(title != ''),
       assert(snippet != ''),
       assert(score >= 0);

  final SpecSectionId sectionId;
  final String title;
  final List<String> parentHeadings;
  final String snippet;
  final double score;
  final SpecProvenance provenance;

  Map<String, Object> toJson() => <String, Object>{
    'sectionId': sectionId.value,
    'relativePath': sectionId.relativePath,
    'anchor': sectionId.anchor,
    'title': title,
    'parentHeadings': parentHeadings,
    'snippet': snippet,
    'score': score,
    'provenance': provenance.toJson(),
  };
}

class SearchSpecResult {
  const SearchSpecResult({
    required this.query,
    required this.matches,
    required this.snapshot,
  });

  final String query;
  final List<SearchSpecMatch> matches;
  final SpecSnapshotMetadata snapshot;

  bool get noResults => matches.isEmpty;

  Map<String, Object> toJson() => <String, Object>{
    'query': query,
    'matches': matches.map((item) => item.toJson()).toList(),
    'noResults': noResults,
    'snapshot': snapshot.toJson(),
  };
}

class GetSpecSectionInput {
  const GetSpecSectionInput({
    required this.sectionId,
    this.specVersion = relGeoMvpSpecVersion,
  }) : assert(specVersion != '');

  final SpecSectionId sectionId;
  final String specVersion;

  Map<String, Object> toJson() => <String, Object>{
    'sectionId': sectionId.value,
    'specVersion': specVersion,
  };
}

class GetSpecSectionResult {
  const GetSpecSectionResult({required this.section, required this.snapshot});

  final SpecSection section;
  final SpecSnapshotMetadata snapshot;

  Map<String, Object> toJson() => <String, Object>{
    'section': section.toJson(),
    'snapshot': snapshot.toJson(),
  };
}

class SpecSearchFixture {
  const SpecSearchFixture({
    required this.id,
    required this.query,
    required this.expectedSectionIds,
    this.expectsNoResults = false,
  }) : assert(id != ''),
       assert(query != '');

  final String id;
  final String query;
  final List<String> expectedSectionIds;
  final bool expectsNoResults;

  Map<String, Object> toJson() => <String, Object>{
    'id': id,
    'query': query,
    'expectedSectionIds': expectedSectionIds,
    'expectsNoResults': expectsNoResults,
  };
}

const relGeoSpecSearchFixtures = <SpecSearchFixture>[
  SpecSearchFixture(
    id: 'box',
    query: 'kotak rect rectangle',
    expectedSectionIds: <String>[
      'geometry/14-geometry-objects.md#143-rect',
      'geometry/14-geometry-objects.md#placement',
    ],
  ),
  SpecSearchFixture(
    id: 'parameters-and-constants',
    query: 'parameters constants',
    expectedSectionIds: <String>[
      'syntax/08-parameters.md#8-parameters',
      'syntax/09-constants.md#9-constants',
    ],
  ),
  SpecSearchFixture(
    id: 'point-on-path',
    query: 'point on path placement',
    expectedSectionIds: <String>[
      'geometry/17-placement.md#173-onpath',
      'geometry/17-placement.md#172-onpoint',
    ],
  ),
  SpecSearchFixture(
    id: 'presentation',
    query: 'dimension annotation views sheets',
    expectedSectionIds: <String>[
      'presentation/22-dimension.md#22-dimension-objects',
      'presentation/23-annotation.md#23-annotation-objects',
      'presentation/25-views-sheets.md#25-views-and-sheets',
    ],
  ),
  SpecSearchFixture(
    id: 'no-result',
    query: 'zzzz-no-relgeo-section-999',
    expectedSectionIds: const <String>[],
    expectsNoResults: true,
  ),
];

class SourceProposal {
  const SourceProposal({
    required this.source,
    required this.summary,
    this.rationale,
    this.basedOn = const <McpProvenance>[],
  });

  final String source;
  final String summary;
  final String? rationale;
  final List<McpProvenance> basedOn;

  /// Validates the provenance chain before a proposal crosses into another
  /// owner or an edit-session boundary. Empty chains remain valid for
  /// intentionally ungrounded drafts; when a chain is present every entry
  /// must describe the requested spec version.
  void validateForRequest({
    required String specVersion,
    bool requireNormativeBasis = false,
  }) {
    if (source.isEmpty || summary.isEmpty) {
      throw const FormatException(
        'Source proposals require source and summary',
      );
    }
    var hasNormativeBasis = false;
    for (final provenance in basedOn) {
      if (provenance.specVersion != specVersion) {
        throw FormatException(
          'Proposal provenance specVersion must match the request: '
          '${provenance.specVersion} != $specVersion',
        );
      }
      if (provenance.isNormative) hasNormativeBasis = true;
    }
    if (requireNormativeBasis && !hasNormativeBasis) {
      throw const FormatException(
        'Proposal requires at least one normative provenance entry',
      );
    }
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'kind': SourceArtifactKind.proposal.name,
    'source': source,
    'summary': summary,
    'rationale': rationale,
    'basedOn': basedOn.map((item) => item.toJson()).toList(),
  };
}

class FindSyntaxInput {
  const FindSyntaxInput({
    required this.query,
    this.specVersion = relGeoMvpSpecVersion,
    this.maxResults = 8,
  }) : assert(query != ''),
       assert(maxResults > 0 && maxResults <= 32);

  final String query;
  final String specVersion;
  final int maxResults;

  Map<String, Object> toJson() => <String, Object>{
    'query': query,
    'specVersion': specVersion,
    'maxResults': maxResults,
  };
}

class GetSyntaxRuleInput {
  const GetSyntaxRuleInput({
    required this.ruleId,
    this.specVersion = relGeoMvpSpecVersion,
  }) : assert(ruleId != '');

  final String ruleId;
  final String specVersion;

  Map<String, Object> toJson() => <String, Object>{
    'ruleId': ruleId,
    'specVersion': specVersion,
  };
}

class GetExamplesInput {
  const GetExamplesInput({
    this.query,
    this.exampleId,
    this.specVersion = relGeoMvpSpecVersion,
    this.maxResults = 6,
  }) : assert(query != null || exampleId != null),
       assert(maxResults > 0 && maxResults <= 24);

  final String? query;
  final String? exampleId;
  final String specVersion;
  final int maxResults;

  Map<String, Object?> toJson() => <String, Object?>{
    'query': query,
    'exampleId': exampleId,
    'specVersion': specVersion,
    'maxResults': maxResults,
  };
}

class CompleteSourceInput {
  const CompleteSourceInput({
    required this.source,
    required this.position,
    this.specVersion = relGeoMvpSpecVersion,
    this.maxResults = 32,
    this.identity,
  }) : assert(maxResults > 0 && maxResults <= 64);

  final String source;
  final TextPosition position;
  final String specVersion;
  final int maxResults;
  final McpLanguageServiceIdentity? identity;

  Map<String, Object> toJson() => <String, Object>{
    'source': source,
    'position': position.toJson(),
    'specVersion': specVersion,
    'maxResults': maxResults,
    if (identity != null) 'identity': identity!.toJson(),
  };
}

class ValidateSourceInput {
  const ValidateSourceInput({
    required this.source,
    this.sourceKind = SourceArtifactKind.input,
    this.specVersion = relGeoMvpSpecVersion,
    this.validationTarget = McpValidationTarget.structural,
    this.includeInfo = false,
    this.identity,
  });

  final String source;
  final SourceArtifactKind sourceKind;
  final String specVersion;
  final McpValidationTarget validationTarget;
  final bool includeInfo;
  final McpLanguageServiceIdentity? identity;

  Map<String, Object> toJson() => <String, Object>{
    'source': source,
    'sourceKind': sourceKind.name,
    'specVersion': specVersion,
    'validationTarget': validationTarget.wireValue,
    'includeInfo': includeInfo,
    if (identity != null) 'identity': identity!.toJson(),
  };
}

class ExplainDiagnosticInput {
  const ExplainDiagnosticInput({
    required this.code,
    this.message,
    this.specVersion = relGeoMvpSpecVersion,
  }) : assert(code != ''),
       assert(specVersion != '');

  final String code;
  final String? message;
  final String specVersion;

  Map<String, Object?> toJson() => <String, Object?>{
    'code': code,
    'message': message,
    'specVersion': specVersion,
  };
}

enum RenderFormat { svg }

class RenderSourceInput {
  const RenderSourceInput({
    required this.source,
    this.format = RenderFormat.svg,
    this.sheetId,
    this.viewId,
    this.sourceKind = SourceArtifactKind.input,
    this.identity,
    this.specVersion = relGeoMvpSpecVersion,
  });

  final String source;
  final RenderFormat format;
  final String? sheetId;
  final String? viewId;
  final SourceArtifactKind sourceKind;
  final McpLanguageServiceIdentity? identity;
  final String specVersion;

  Map<String, Object?> toJson() => <String, Object?>{
    'source': source,
    'format': format.name,
    'sheetId': sheetId,
    'viewId': viewId,
    'sourceKind': sourceKind.name,
    if (identity != null) 'identity': identity!.toJson(),
    'specVersion': specVersion,
  };
}

class RelGeoDiagnostic {
  const RelGeoDiagnostic({
    required this.code,
    required this.message,
    required this.severity,
    required this.origin,
    this.range,
    this.phase,
    this.path,
    this.mode,
    this.provenance,
  });

  final String code;
  final String message;
  final DiagnosticSeverity severity;
  final TextRange? range;
  final McpProvenanceSource origin;
  final String? phase;
  final String? path;
  final String? mode;
  final McpProvenance? provenance;

  Map<String, Object?> toJson() => <String, Object?>{
    'code': code,
    'message': message,
    'severity': severity.name,
    'range': range?.toJson(),
    'origin': origin.wireValue,
    if (phase != null) 'phase': phase!,
    if (path != null) 'path': path!,
    if (mode != null) 'mode': mode!,
    'provenance': provenance?.toJson(),
  };
}

/// Explicit producer-side diagnostic fields accepted by the MCP adapter.
///
/// Core and language-service owners can map their native diagnostic objects to
/// this DTO without losing normative code, range, origin, phase, path, or the
/// revision that produced the result. Provenance is required here so a
/// producer-backed result cannot silently cross the MCP boundary untraceable.
class McpProducerDiagnostic {
  const McpProducerDiagnostic({
    required this.code,
    required this.message,
    required this.severity,
    required this.origin,
    required this.provenance,
    this.range,
    this.phase,
    this.path,
    this.mode,
  });

  final String code;
  final String message;
  final DiagnosticSeverity severity;
  final McpProvenanceSource origin;
  final McpProvenance provenance;
  final TextRange? range;
  final String? phase;
  final String? path;
  final String? mode;

  RelGeoDiagnostic toMcpDiagnostic() => RelGeoDiagnostic(
    code: code,
    message: message,
    severity: severity,
    origin: origin,
    range: range,
    phase: phase,
    path: path,
    mode: mode,
    provenance: provenance,
  );
}

/// Producer validation result mapped into the lossless MCP validation DTO.
class McpProducerValidationResult {
  const McpProducerValidationResult({
    required this.source,
    required this.sourceKind,
    required this.valid,
    required this.specVersion,
    required this.provenance,
    required this.diagnostics,
    this.identity,
    this.readiness,
    this.recoveryState,
  });

  final String source;
  final SourceArtifactKind sourceKind;
  final bool valid;
  final String specVersion;
  final McpProvenance provenance;
  final List<McpProducerDiagnostic> diagnostics;
  final McpLanguageServiceIdentity? identity;
  final String? readiness;
  final String? recoveryState;

  ValidationResult toMcpResult() => ValidationResult(
    source: source,
    sourceKind: sourceKind,
    valid: valid,
    specVersion: specVersion,
    diagnostics: diagnostics
        .map((diagnostic) => diagnostic.toMcpDiagnostic())
        .toList(growable: false),
    provenance: provenance,
    identity: identity,
    readiness: readiness,
    recoveryState: recoveryState,
  );
}

/// Explicit producer-side completion proposal. Each proposal carries the
/// ordered provenance chain used by the language-service producer.
class McpProducerCompletionProposal {
  const McpProducerCompletionProposal({
    required this.label,
    required this.insertText,
    required this.kind,
    required this.basedOn,
    this.detail,
    this.documentation,
    this.replacementRange,
  });

  final String label;
  final String insertText;
  final String kind;
  final List<McpProvenance> basedOn;
  final String? detail;
  final String? documentation;
  final TextRange? replacementRange;

  CompletionProposal toMcpProposal() => CompletionProposal(
    label: label,
    insertText: insertText,
    kind: kind,
    detail: detail,
    documentation: documentation,
    replacementRange: replacementRange,
    basedOn: List<McpProvenance>.unmodifiable(basedOn),
  );
}

/// Producer completion result mapped into the MCP completion DTO.
class McpProducerCompletionResult {
  const McpProducerCompletionResult({required this.items, this.identity});

  final List<McpProducerCompletionProposal> items;
  final McpLanguageServiceIdentity? identity;

  CompletionResult toMcpResult() => CompletionResult(
    items: items.map((item) => item.toMcpProposal()).toList(growable: false),
    identity: identity,
  );
}

/// Lossless domain failure envelope used when Core/Language Service/renderer
/// owners cross the MCP boundary. It preserves the fields needed to explain a
/// failure without making the adapter the semantic owner.
class McpDomainError {
  const McpDomainError({
    required this.code,
    required this.message,
    required this.severity,
    required this.origin,
    this.range,
    this.phase,
    this.path,
    this.provenance,
  });

  final String code;
  final String message;
  final DiagnosticSeverity severity;
  final McpProvenanceSource origin;
  final TextRange? range;
  final String? phase;
  final String? path;
  final McpProvenance? provenance;

  RelGeoDiagnostic toDiagnostic() => RelGeoDiagnostic(
    code: code,
    message: message,
    severity: severity,
    origin: origin,
    range: range,
    phase: phase,
    path: path,
    provenance: provenance,
  );

  Map<String, Object?> toJson() => toDiagnostic().toJson();
}

class McpDiagnosticDefinition {
  const McpDiagnosticDefinition({
    required this.code,
    required this.title,
    required this.explanation,
    required this.severity,
  }) : assert(code != ''),
       assert(title != ''),
       assert(explanation != '');

  final String code;
  final String title;
  final String explanation;
  final DiagnosticSeverity severity;

  Map<String, Object> toJson() => <String, Object>{
    'code': code,
    'title': title,
    'explanation': explanation,
    'severity': severity.name,
  };
}

/// Versioned diagnostic catalog supplied by the owner of the diagnostic
/// vocabulary. The MCP adapter only serializes and bounds it.
class McpDiagnosticCatalog {
  const McpDiagnosticCatalog({
    required this.specVersion,
    required this.revision,
    required this.digest,
    required this.sourceUrl,
    required this.entries,
  }) : assert(specVersion != ''),
       assert(revision != ''),
       assert(digest != ''),
       assert(sourceUrl != '');

  final String specVersion;
  final String revision;
  final String digest;
  final String sourceUrl;
  final List<McpDiagnosticDefinition> entries;

  Map<String, Object> toJson() => <String, Object>{
    'specVersion': specVersion,
    'revision': revision,
    'digest': digest,
    'sourceUrl': sourceUrl,
    'diagnostics': entries.map((entry) => entry.toJson()).toList(),
  };
}

class SyntaxMatch {
  const SyntaxMatch({
    required this.ruleId,
    required this.title,
    required this.summary,
    required this.provenance,
  });

  final String ruleId;
  final String title;
  final String summary;
  final McpProvenance provenance;

  Map<String, Object> toJson() => <String, Object>{
    'ruleId': ruleId,
    'title': title,
    'summary': summary,
    'provenance': provenance.toJson(),
  };
}

class FindSyntaxResult {
  const FindSyntaxResult({required this.query, required this.matches});

  final String query;
  final List<SyntaxMatch> matches;

  Map<String, Object> toJson() => <String, Object>{
    'query': query,
    'matches': matches.map((item) => item.toJson()).toList(),
  };
}

class SyntaxRuleResult {
  const SyntaxRuleResult({required this.documentation});

  final DocumentationResult documentation;

  Map<String, Object> toJson() => <String, Object>{
    'documentation': documentation.toJson(),
    'normative': documentation.provenance.isNormative,
  };
}

class ExampleResult {
  const ExampleResult({
    required this.exampleId,
    required this.title,
    required this.source,
    required this.provenance,
    this.description,
    this.semanticallyValid,
    this.validationProvenance,
  });

  final String exampleId;
  final String title;
  final String source;
  final String? description;
  final McpProvenance provenance;

  /// Null means the example owner did not make a semantic-validity claim.
  /// The adapter never upgrades that absence into a success claim.
  final bool? semanticallyValid;
  final McpProvenance? validationProvenance;

  Map<String, Object?> toJson() => <String, Object?>{
    'exampleId': exampleId,
    'title': title,
    'source': source,
    'description': description,
    'provenance': provenance.toJson(),
    if (semanticallyValid != null) 'semanticallyValid': semanticallyValid!,
    if (validationProvenance != null)
      'validationProvenance': validationProvenance!.toJson(),
  };
}

class ExamplesResult {
  const ExamplesResult({required this.examples});

  final List<ExampleResult> examples;

  Map<String, Object> toJson() => <String, Object>{
    'examples': examples.map((item) => item.toJson()).toList(),
  };
}

class CompletionProposal {
  const CompletionProposal({
    required this.label,
    required this.insertText,
    required this.kind,
    this.detail,
    this.documentation,
    this.replacementRange,
    this.basedOn = const <McpProvenance>[],
  });

  final String label;
  final String insertText;
  final String kind;
  final String? detail;
  final String? documentation;
  final TextRange? replacementRange;

  /// Ordered sources used to derive this proposal. This is explanatory
  /// provenance and is never an applied-edit instruction.
  final List<McpProvenance> basedOn;

  Map<String, Object?> toJson() => <String, Object?>{
    'kind': 'completion-proposal',
    'label': label,
    'insertText': insertText,
    'completionKind': kind,
    'detail': detail,
    'documentation': documentation,
    'replacementRange': replacementRange?.toJson(),
    'basedOn': basedOn.map((item) => item.toJson()).toList(),
  };
}

class CompletionResult {
  const CompletionResult({required this.items, this.identity});

  final List<CompletionProposal> items;
  final McpLanguageServiceIdentity? identity;

  CompletionResult withIdentity(McpLanguageServiceIdentity value) =>
      identity == null ? CompletionResult(items: items, identity: value) : this;

  CompletionResult withIdentityIfMissing(McpLanguageServiceIdentity? value) =>
      value == null ? this : withIdentity(value);

  Map<String, Object> toJson() => <String, Object>{
    'items': items.map((item) => item.toJson()).toList(),
    if (identity != null) 'identity': identity!.toJson(),
  };
}

class ValidationResult {
  const ValidationResult({
    required this.source,
    required this.sourceKind,
    required this.valid,
    required this.specVersion,
    required this.diagnostics,
    required this.provenance,
    this.identity,
    this.readiness,
    this.recoveryState,
  });

  final String source;
  final SourceArtifactKind sourceKind;
  final bool valid;
  final String specVersion;
  final List<RelGeoDiagnostic> diagnostics;
  final McpProvenance provenance;
  final McpLanguageServiceIdentity? identity;
  final String? readiness;
  final String? recoveryState;

  ValidationResult withIdentity(McpLanguageServiceIdentity value) =>
      identity == null
      ? ValidationResult(
          source: source,
          sourceKind: sourceKind,
          valid: valid,
          specVersion: specVersion,
          diagnostics: diagnostics,
          provenance: provenance,
          identity: value,
          readiness: readiness,
          recoveryState: recoveryState,
        )
      : this;

  ValidationResult withIdentityIfMissing(McpLanguageServiceIdentity? value) =>
      value == null ? this : withIdentity(value);

  Map<String, Object> toJson() => <String, Object>{
    'source': source,
    'sourceKind': sourceKind.name,
    'valid': valid,
    'specVersion': specVersion,
    'diagnostics': diagnostics.map((item) => item.toJson()).toList(),
    'provenance': provenance.toJson(),
    if (identity != null) 'identity': identity!.toJson(),
    if (readiness != null) 'readiness': readiness!,
    if (recoveryState != null) 'recoveryState': recoveryState!,
  };
}

class DiagnosticExplanationResult {
  const DiagnosticExplanationResult({required this.documentation, this.code});

  final DocumentationResult documentation;
  final String? code;

  Map<String, Object> toJson() => <String, Object>{
    if (code != null) 'code': code!,
    'documentation': documentation.toJson(),
  };
}

class RenderResult {
  const RenderResult({
    required this.format,
    required this.content,
    required this.provenance,
    this.sheetId,
    this.viewId,
    this.identity,
  });

  final RenderFormat format;
  final String content;
  final McpProvenance provenance;
  final String? sheetId;
  final String? viewId;
  final McpLanguageServiceIdentity? identity;

  /// Preserves a requested render target when the owner returns a legacy
  /// result without one. The dispatcher still rejects an explicit mismatch.
  RenderResult withSheetIdIfMissing(String? requestedSheetId) {
    if (sheetId != null || requestedSheetId == null) return this;
    return RenderResult(
      format: format,
      content: content,
      provenance: provenance,
      sheetId: requestedSheetId,
      viewId: viewId,
      identity: identity,
    );
  }

  RenderResult withViewIdIfMissing(String? requestedViewId) {
    if (viewId != null || requestedViewId == null) return this;
    return RenderResult(
      format: format,
      content: content,
      provenance: provenance,
      sheetId: sheetId,
      viewId: requestedViewId,
      identity: identity,
    );
  }

  RenderResult withIdentityIfMissing(McpLanguageServiceIdentity? value) {
    if (identity != null || value == null) return this;
    return RenderResult(
      format: format,
      content: content,
      provenance: provenance,
      sheetId: sheetId,
      viewId: viewId,
      identity: value,
    );
  }

  Map<String, Object> toJson() => <String, Object>{
    'format': format.name,
    'content': content,
    'provenance': provenance.toJson(),
    if (sheetId != null) 'sheetId': sheetId!,
    if (viewId != null) 'viewId': viewId!,
    if (identity != null) 'identity': identity!.toJson(),
  };
}

enum RelGeoResourceKind {
  specIndex,
  specRule,
  specSection,
  examplesIndex,
  example,
  diagnosticsCatalog,
  activeDocument,
  activeDiagnostics,
}

/// Canonical resource URI parser shared by transports. It never resolves a
/// file path, so resource access cannot become arbitrary filesystem access.
class RelGeoResourceUri {
  const RelGeoResourceUri._(this.kind, this.id);

  final RelGeoResourceKind kind;
  final String? id;

  factory RelGeoResourceUri.parse(String value) {
    final parsed = Uri.tryParse(value);
    if (parsed == null || parsed.scheme != 'relgeo' || parsed.query != '') {
      throw FormatException('Invalid RelGeo resource URI', value);
    }
    final segments = parsed.pathSegments;
    if (parsed.host == 'spec' && _matches(segments, ['index'])) {
      return const RelGeoResourceUri._(RelGeoResourceKind.specIndex, null);
    }
    if (parsed.host == 'spec' &&
        segments.length == 2 &&
        segments[0] == 'rules') {
      return RelGeoResourceUri._(RelGeoResourceKind.specRule, segments[1]);
    }
    if (parsed.host == 'spec' &&
        segments.length == 2 &&
        segments[0] == 'sections') {
      // Uri.pathSegments already returns the decoded segment. Decode exactly
      // once so anchors containing a literal percent sign remain round-trip
      // safe through [RelGeoResourceUri.specSection].
      final sectionId = segments[1];
      SpecSectionId.parse(sectionId);
      return RelGeoResourceUri._(RelGeoResourceKind.specSection, sectionId);
    }
    if (parsed.host == 'examples' && _matches(segments, ['index'])) {
      return const RelGeoResourceUri._(RelGeoResourceKind.examplesIndex, null);
    }
    if (parsed.host == 'examples' && segments.length == 1) {
      return RelGeoResourceUri._(RelGeoResourceKind.example, segments[0]);
    }
    if (parsed.host == 'diagnostics' && _matches(segments, ['catalog'])) {
      return const RelGeoResourceUri._(
        RelGeoResourceKind.diagnosticsCatalog,
        null,
      );
    }
    if (parsed.host == 'document' && _matches(segments, ['active'])) {
      return const RelGeoResourceUri._(RelGeoResourceKind.activeDocument, null);
    }
    if (parsed.host == 'document' &&
        _matches(segments, ['active', 'diagnostics'])) {
      return const RelGeoResourceUri._(
        RelGeoResourceKind.activeDiagnostics,
        null,
      );
    }
    throw FormatException('Unsupported RelGeo resource URI', value);
  }

  factory RelGeoResourceUri.specIndex() =>
      const RelGeoResourceUri._(RelGeoResourceKind.specIndex, null);

  factory RelGeoResourceUri.specRule(String ruleId) =>
      RelGeoResourceUri._(RelGeoResourceKind.specRule, _requiredId(ruleId));

  factory RelGeoResourceUri.specSection(String sectionId) {
    final parsed = SpecSectionId.parse(sectionId);
    return RelGeoResourceUri._(RelGeoResourceKind.specSection, parsed.value);
  }

  factory RelGeoResourceUri.examplesIndex() =>
      const RelGeoResourceUri._(RelGeoResourceKind.examplesIndex, null);

  factory RelGeoResourceUri.example(String exampleId) =>
      RelGeoResourceUri._(RelGeoResourceKind.example, _requiredId(exampleId));

  factory RelGeoResourceUri.diagnosticsCatalog() =>
      const RelGeoResourceUri._(RelGeoResourceKind.diagnosticsCatalog, null);

  factory RelGeoResourceUri.activeDocument() =>
      const RelGeoResourceUri._(RelGeoResourceKind.activeDocument, null);

  factory RelGeoResourceUri.activeDiagnostics() =>
      const RelGeoResourceUri._(RelGeoResourceKind.activeDiagnostics, null);

  String get value {
    switch (kind) {
      case RelGeoResourceKind.specIndex:
        return 'relgeo://spec/index';
      case RelGeoResourceKind.specRule:
        return 'relgeo://spec/rules/${Uri.encodeComponent(id!)}';
      case RelGeoResourceKind.specSection:
        return 'relgeo://spec/sections/${Uri.encodeComponent(id!)}';
      case RelGeoResourceKind.examplesIndex:
        return 'relgeo://examples/index';
      case RelGeoResourceKind.example:
        return 'relgeo://examples/${Uri.encodeComponent(id!)}';
      case RelGeoResourceKind.diagnosticsCatalog:
        return 'relgeo://diagnostics/catalog';
      case RelGeoResourceKind.activeDocument:
        return 'relgeo://document/active';
      case RelGeoResourceKind.activeDiagnostics:
        return 'relgeo://document/active/diagnostics';
    }
  }

  @override
  String toString() => value;

  static bool _matches(List<String> actual, List<String> expected) {
    if (actual.length != expected.length) return false;
    for (var index = 0; index < actual.length; index++) {
      if (actual[index] != expected[index]) return false;
    }
    return true;
  }

  static String _requiredId(String value) {
    if (value.isEmpty || value.contains('/')) {
      throw ArgumentError.value(value, 'id', 'must be a single URI segment');
    }
    return value;
  }
}

enum McpToolAccess { readOnly, readWrite }

class RelGeoToolContract {
  const RelGeoToolContract({
    required this.name,
    required this.description,
    required this.access,
    required this.inputType,
    required this.outputType,
    required this.inputSchema,
    this.requiresActiveDocument = false,
    this.compatibilityAliases = const <String>[],
  });

  final String name;
  final String description;
  final McpToolAccess access;
  final String inputType;
  final String outputType;
  final Map<String, Object?> inputSchema;
  final bool requiresActiveDocument;
  final List<String> compatibilityAliases;

  Map<String, Object?> toJson() => <String, Object?>{
    'name': name,
    'description': description,
    'access': access.name,
    'inputType': inputType,
    'outputType': outputType,
    'inputSchema': inputSchema,
    'requiresActiveDocument': requiresActiveDocument,
    if (compatibilityAliases.isNotEmpty)
      'compatibilityAliases': compatibilityAliases,
  };
}

/// Catalog for the Plan 14 retrieval tools. It remains separate from
/// [relGeoMvpToolContracts] so the adapter can advertise it conditionally only
/// when a host supplies the pinned full-spec index.
const relGeoSpecRetrievalToolContracts = <RelGeoToolContract>[
  RelGeoToolContract(
    name: 'relgeo_search_spec',
    description:
        'Search the complete pinned RelGeo Markdown spec snapshot by lexical relevance.',
    access: McpToolAccess.readOnly,
    inputType: 'SearchSpecInput',
    outputType: 'SearchSpecResult',
    compatibilityAliases: <String>['relgeo_find_syntax'],
    inputSchema: <String, Object?>{
      'type': 'object',
      'additionalProperties': false,
      'required': <String>['query'],
      'properties': <String, Object?>{
        'query': <String, Object?>{
          'type': 'string',
          'minLength': 1,
          'maxLength': 512,
        },
        'specVersion': <String, Object?>{
          'type': 'string',
          'minLength': 1,
          'default': relGeoMvpSpecVersion,
        },
        'maxResults': <String, Object?>{
          'type': 'integer',
          'minimum': 1,
          'maximum': 32,
          'default': 8,
        },
      },
    },
  ),
  RelGeoToolContract(
    name: 'relgeo_get_spec_section',
    description:
        'Read one complete section from the pinned RelGeo Markdown spec snapshot.',
    access: McpToolAccess.readOnly,
    inputType: 'GetSpecSectionInput',
    outputType: 'GetSpecSectionResult',
    inputSchema: <String, Object?>{
      'type': 'object',
      'additionalProperties': false,
      'required': <String>['sectionId'],
      'properties': <String, Object?>{
        'sectionId': <String, Object?>{
          'type': 'string',
          'minLength': 3,
          'pattern': r'^[^/].*\.md#[^#]+$',
        },
        'specVersion': <String, Object?>{
          'type': 'string',
          'minLength': 1,
          'default': relGeoMvpSpecVersion,
        },
      },
    },
  ),
];

const relGeoMvpToolContracts = <RelGeoToolContract>[
  RelGeoToolContract(
    name: 'relgeo_find_syntax',
    description: 'Find normative RelGeo syntax rules for an authoring query.',
    access: McpToolAccess.readOnly,
    inputType: 'FindSyntaxInput',
    outputType: 'FindSyntaxResult',
    inputSchema: <String, Object?>{
      'type': 'object',
      'additionalProperties': false,
      'required': <String>['query'],
      'properties': <String, Object?>{
        'query': <String, Object?>{'type': 'string', 'minLength': 1},
        'specVersion': <String, Object?>{'type': 'string', 'default': '0.5'},
        'maxResults': <String, Object?>{
          'type': 'integer',
          'minimum': 1,
          'maximum': 32,
          'default': 8,
        },
      },
    },
  ),
  RelGeoToolContract(
    name: 'relgeo_get_syntax_rule',
    description: 'Read one normative rule from the versioned RelGeo spec.',
    access: McpToolAccess.readOnly,
    inputType: 'GetSyntaxRuleInput',
    outputType: 'SyntaxRuleResult',
    inputSchema: <String, Object?>{
      'type': 'object',
      'additionalProperties': false,
      'required': <String>['ruleId'],
      'properties': <String, Object?>{
        'ruleId': <String, Object?>{'type': 'string', 'minLength': 1},
        'specVersion': <String, Object?>{'type': 'string', 'default': '0.5'},
      },
    },
  ),
  RelGeoToolContract(
    name: 'relgeo_get_examples',
    description: 'Read versioned examples without treating them as normative.',
    access: McpToolAccess.readOnly,
    inputType: 'GetExamplesInput',
    outputType: 'ExamplesResult',
    inputSchema: <String, Object?>{
      'type': 'object',
      'additionalProperties': false,
      'anyOf': <Object?>[
        <String, Object?>{
          'required': <String>['query'],
        },
        <String, Object?>{
          'required': <String>['exampleId'],
        },
      ],
      'properties': <String, Object?>{
        'query': <String, Object?>{'type': 'string', 'minLength': 1},
        'exampleId': <String, Object?>{'type': 'string', 'minLength': 1},
        'specVersion': <String, Object?>{
          'type': 'string',
          'minLength': 1,
          'default': '0.5',
        },
        'maxResults': <String, Object?>{
          'type': 'integer',
          'minimum': 1,
          'maximum': 24,
          'default': 6,
        },
      },
    },
  ),
  RelGeoToolContract(
    name: 'relgeo_complete_source',
    description: 'Return bounded completion proposals at one source position.',
    access: McpToolAccess.readOnly,
    inputType: 'CompleteSourceInput',
    outputType: 'CompletionResult',
    inputSchema: <String, Object?>{
      'type': 'object',
      'additionalProperties': false,
      'required': <String>['source', 'position'],
      'properties': <String, Object?>{
        'source': <String, Object?>{
          'type': 'string',
          'maxLength': McpReadOnlyBounds.maxSourceCodeUnits,
        },
        'position': <String, Object?>{
          'type': 'object',
          'additionalProperties': false,
          'required': <String>['line', 'character'],
          'properties': <String, Object?>{
            'line': <String, Object?>{'type': 'integer', 'minimum': 0},
            'character': <String, Object?>{'type': 'integer', 'minimum': 0},
          },
        },
        'specVersion': <String, Object?>{
          'type': 'string',
          'minLength': 1,
          'default': '0.5',
        },
        'maxResults': <String, Object?>{
          'type': 'integer',
          'minimum': 1,
          'maximum': 64,
          'default': 32,
        },
        'identity': <String, Object?>{
          'type': 'object',
          'additionalProperties': false,
          'required': <String>['documentId', 'version', 'requestId'],
          'properties': <String, Object?>{
            'documentId': <String, Object?>{'type': 'string', 'minLength': 1},
            'version': <String, Object?>{'type': 'integer', 'minimum': 0},
            'requestId': <String, Object?>{'type': 'string', 'minLength': 1},
            'specVersion': <String, Object?>{'type': 'string', 'minLength': 1},
            'sourceRevision': <String, Object?>{
              'type': 'string',
              'minLength': 1,
            },
            'protocolVersion': <String, Object?>{
              'type': 'string',
              'minLength': 1,
            },
            'positionEncoding': <String, Object?>{
              'type': 'string',
              'enum': <String>['utf-16'],
            },
          },
        },
      },
    },
  ),
  RelGeoToolContract(
    name: 'relgeo_validate_source',
    description: 'Parse and validate source using the shared core contract.',
    access: McpToolAccess.readOnly,
    inputType: 'ValidateSourceInput',
    outputType: 'ValidationResult',
    inputSchema: <String, Object?>{
      'type': 'object',
      'additionalProperties': false,
      'required': <String>['source'],
      'properties': <String, Object?>{
        'source': <String, Object?>{
          'type': 'string',
          'maxLength': McpReadOnlyBounds.maxSourceCodeUnits,
        },
        'sourceKind': <String, Object?>{
          'type': 'string',
          'enum': <String>['input', 'proposal', 'activeDocument'],
          'default': 'input',
        },
        'specVersion': <String, Object?>{'type': 'string', 'default': '0.5'},
        'validationTarget': <String, Object?>{
          'type': 'string',
          'enum': <String>['structural', 'semantic', 'resolve-ready'],
          'default': 'structural',
        },
        'includeInfo': <String, Object?>{'type': 'boolean', 'default': false},
        'identity': <String, Object?>{
          'type': 'object',
          'additionalProperties': false,
          'required': <String>['documentId', 'version', 'requestId'],
          'properties': <String, Object?>{
            'documentId': <String, Object?>{'type': 'string', 'minLength': 1},
            'version': <String, Object?>{'type': 'integer', 'minimum': 0},
            'requestId': <String, Object?>{'type': 'string', 'minLength': 1},
            'specVersion': <String, Object?>{'type': 'string', 'minLength': 1},
            'sourceRevision': <String, Object?>{
              'type': 'string',
              'minLength': 1,
            },
            'protocolVersion': <String, Object?>{
              'type': 'string',
              'minLength': 1,
            },
            'positionEncoding': <String, Object?>{
              'type': 'string',
              'enum': <String>['utf-16'],
            },
          },
        },
      },
    },
  ),
  RelGeoToolContract(
    name: 'relgeo_explain_diagnostic',
    description: 'Explain a diagnostic using versioned documentation.',
    access: McpToolAccess.readOnly,
    inputType: 'ExplainDiagnosticInput',
    outputType: 'DiagnosticExplanationResult',
    inputSchema: <String, Object?>{
      'type': 'object',
      'additionalProperties': false,
      'required': <String>['code'],
      'properties': <String, Object?>{
        'code': <String, Object?>{'type': 'string', 'minLength': 1},
        'message': <String, Object?>{'type': 'string'},
        'specVersion': <String, Object?>{
          'type': 'string',
          'minLength': 1,
          'default': relGeoMvpSpecVersion,
        },
      },
    },
  ),
  RelGeoToolContract(
    name: 'relgeo_render_source',
    description:
        'Render source to an in-memory SVG result; no file is written.',
    access: McpToolAccess.readOnly,
    inputType: 'RenderSourceInput',
    outputType: 'RenderResult',
    inputSchema: <String, Object?>{
      'type': 'object',
      'additionalProperties': false,
      'required': <String>['source'],
      'properties': <String, Object?>{
        'source': <String, Object?>{
          'type': 'string',
          'maxLength': McpReadOnlyBounds.maxSourceCodeUnits,
        },
        'format': <String, Object?>{
          'type': 'string',
          'enum': <String>['svg'],
          'default': 'svg',
        },
        'sheetId': <String, Object?>{'type': 'string'},
        'specVersion': <String, Object?>{
          'type': 'string',
          'minLength': 1,
          'default': '0.5',
        },
      },
    },
  ),
];

const relGeoMvpResourceUris = <String>[
  'relgeo://spec/index',
  'relgeo://spec/rules/{ruleId}',
  'relgeo://examples/index',
  'relgeo://examples/{exampleId}',
  'relgeo://diagnostics/catalog',
  'relgeo://document/active',
  'relgeo://document/active/diagnostics',
];

/// Resource templates reserved for the full-spec adapter boundary.
const relGeoSpecRetrievalResourceUris = <String>['relgeo://spec/index'];

const relGeoSpecSectionResourceTemplate = 'relgeo://spec/sections/{sectionId}';
