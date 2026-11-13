import 'dart:async';
import 'dart:convert';

import '../contract/mcp_schema.dart';
import '../contract/session_bridge.dart';
import '../spec/spec_index.dart';

/// A protocol-level invalid request or method error.
class McpDispatchException implements Exception {
  const McpDispatchException(
    this.code,
    this.message, {
    this.data,
    this.category,
  });

  final int code;
  final String message;
  final Map<String, Object?>? data;
  final McpErrorCategory? category;

  Map<String, Object?> toJson() => <String, Object?>{
    'code': code,
    'message': message,
    if (category != null) 'category': category!.wireValue,
    if (data != null) 'data': data,
  };

  @override
  String toString() => 'McpDispatchException($code): $message';
}

/// Tracks in-flight JSON-RPC requests without coupling the router to a
/// transport. A cancellation notification may arrive while an owner callback
/// is awaiting; the token then remains cancelled until the request observes it.
class McpRequestCancellationRegistry {
  final Map<Object, McpCancellationToken> _active =
      <Object, McpCancellationToken>{};

  McpCancellationToken? begin(Object? requestId) {
    if (requestId is! String && requestId is! num) return null;
    final key = requestId as Object;
    final token = McpCancellationToken();
    _active[key] = token;
    return token;
  }

  void cancel(Object? requestId, [String reason = 'Request cancelled']) {
    if (requestId is! String && requestId is! num) return;
    final key = requestId as Object;
    _active[key]?.cancel(reason);
  }

  void cancelAll([String reason = 'MCP server stopped']) {
    for (final token in _active.values) {
      token.cancel(reason);
    }
  }

  void finish(Object? requestId) {
    if (requestId is! String && requestId is! num) return;
    final key = requestId as Object;
    _active.remove(key);
  }
}

typedef FindSyntaxHandler =
    FutureOr<FindSyntaxResult> Function(FindSyntaxInput input);
typedef GetSyntaxRuleHandler =
    FutureOr<SyntaxRuleResult> Function(GetSyntaxRuleInput input);
typedef GetExamplesHandler =
    FutureOr<ExamplesResult> Function(GetExamplesInput input);
typedef CompleteSourceHandler =
    FutureOr<CompletionResult> Function(CompleteSourceInput input);
typedef ValidateSourceHandler =
    FutureOr<ValidationResult> Function(ValidateSourceInput input);
typedef ExplainDiagnosticHandler =
    FutureOr<DiagnosticExplanationResult> Function(
      ExplainDiagnosticInput input,
    );
typedef RenderSourceHandler =
    FutureOr<RenderResult> Function(RenderSourceInput input);

/// Typed owner callbacks used by the protocol adapter.
///
/// The adapter owns wire validation and result serialization. The callbacks
/// remain owned by `spec/id`, `core`, `language-service`, and `renderer-svg`
/// integrations, so the pure-Dart package does not invent a second semantic
/// engine.
class RelGeoMcpToolHandlers {
  const RelGeoMcpToolHandlers({
    required this.findSyntax,
    required this.getSyntaxRule,
    required this.getExamples,
    required this.completeSource,
    required this.validateSource,
    required this.explainDiagnostic,
    required this.renderSource,
  });

  final FindSyntaxHandler findSyntax;
  final GetSyntaxRuleHandler getSyntaxRule;
  final GetExamplesHandler getExamples;
  final CompleteSourceHandler completeSource;
  final ValidateSourceHandler validateSource;
  final ExplainDiagnosticHandler explainDiagnostic;
  final RenderSourceHandler renderSource;
}

/// The canonical resource payload returned by `resources/read`.
class McpResourceContent {
  const McpResourceContent({
    required this.uri,
    required this.mimeType,
    required this.text,
    this.provenance,
    this.cacheIdentity,
  });

  final String uri;
  final String mimeType;
  final String text;
  final McpProvenance? provenance;
  final McpResourceCacheIdentity? cacheIdentity;

  McpResourceContent withCacheIdentity(McpResourceCacheIdentity identity) =>
      McpResourceContent(
        uri: uri,
        mimeType: mimeType,
        text: text,
        provenance: provenance,
        cacheIdentity: identity,
      );

  Map<String, Object?> toJson() => <String, Object?>{
    'uri': uri,
    'mimeType': mimeType,
    'text': text,
    if (provenance != null) 'provenance': provenance!.toJson(),
    if (cacheIdentity != null) 'cache': cacheIdentity!.toJson(),
  };
}

/// Small, identity-aware cache for explanatory/diagnostic resources.
///
/// The cache never decides semantic meaning. It only returns a content item
/// when the requested version/revision/digest matches and the bounded TTL has
/// not elapsed. A caller can explicitly store a `fallback` state so offline
/// fallback is visible to the client.
class McpResourceCache {
  McpResourceCache({
    DateTime Function()? clock,
    this.defaultTtl = const Duration(minutes: 15),
    this.maxTtl = const Duration(hours: 24),
  }) : _clock = clock ?? DateTime.now {
    if (defaultTtl <= Duration.zero || defaultTtl > maxTtl) {
      throw ArgumentError.value(defaultTtl, 'defaultTtl');
    }
    if (maxTtl <= Duration.zero) {
      throw ArgumentError.value(maxTtl, 'maxTtl');
    }
  }

  final DateTime Function() _clock;
  final Duration defaultTtl;
  final Duration maxTtl;
  final Map<String, McpResourceContent> _entries =
      <String, McpResourceContent>{};

  McpResourceContent? read(
    String uri, {
    String? specVersion,
    String? revision,
    String? digest,
  }) {
    final content = _entries[uri];
    final identity = content?.cacheIdentity;
    if (content == null || identity == null) return null;
    if (!identity.isFreshAt(_clock())) {
      _entries.remove(uri);
      return null;
    }
    if ((specVersion != null && identity.specVersion != specVersion) ||
        (revision != null && identity.revision != revision) ||
        (digest != null && identity.digest != digest)) {
      return null;
    }
    return content;
  }

  McpResourceContent put(
    McpResourceContent content, {
    required String specVersion,
    required String revision,
    required String digest,
    Duration? ttl,
    String state = 'cache',
  }) {
    final effectiveTtl = ttl ?? defaultTtl;
    if (effectiveTtl <= Duration.zero || effectiveTtl > maxTtl) {
      throw ArgumentError.value(effectiveTtl, 'ttl');
    }
    if (state.isEmpty) throw ArgumentError.value(state, 'state');
    final fetchedAt = _clock().toUtc();
    final identity = McpResourceCacheIdentity(
      specVersion: specVersion,
      revision: revision,
      digest: digest,
      state: state,
      fetchedAt: fetchedAt,
      expiresAt: fetchedAt.add(effectiveTtl),
    );
    final cached = content.withCacheIdentity(identity);
    _entries[content.uri] = cached;
    return cached;
  }

  McpResourceContent putFallback(
    McpResourceContent content, {
    required String specVersion,
    required String revision,
    required String digest,
    Duration? ttl,
  }) => put(
    content,
    specVersion: specVersion,
    revision: revision,
    digest: digest,
    ttl: ttl,
    state: 'fallback',
  );
}

/// Read-only resource resolver with explicit active-document handling.
class RelGeoMcpResourceStore {
  RelGeoMcpResourceStore({
    Map<String, McpResourceContent> staticResources =
        const <String, McpResourceContent>{},
    this.activeBridge,
    this.specIndex,
    this.diagnosticCatalog,
    this.cache,
  }) : _staticResources = Map<String, McpResourceContent>.unmodifiable(
         staticResources,
       );

  final Map<String, McpResourceContent> _staticResources;
  final RelGeoAgentBridge? activeBridge;
  final SpecSectionIndex? specIndex;
  final McpDiagnosticCatalog? diagnosticCatalog;
  final McpResourceCache? cache;

  List<Map<String, Object?>> listResources({bool includeUnavailable = true}) {
    final uris = <String>{
      if (includeUnavailable) ...relGeoMvpResourceUris,
      if (specIndex != null) ...relGeoSpecRetrievalResourceUris,
      ..._staticResources.keys,
      if (activeBridge != null) ...<String>[
        RelGeoResourceUri.activeDocument().value,
        RelGeoResourceUri.activeDiagnostics().value,
      ],
    };
    return uris
        .map(
          (uri) => <String, Object?>{
            'uri': uri,
            'name': _resourceName(uri),
            'mimeType': 'application/json',
          },
        )
        .toList(growable: false);
  }

  List<Map<String, Object?>> listResourceTemplates() {
    if (specIndex == null) return const <Map<String, Object?>>[];
    return const <Map<String, Object?>>[
      <String, Object?>{
        'uriTemplate': relGeoSpecSectionResourceTemplate,
        'name': 'RelGeo specification section',
        'description':
            'Read one complete section from the pinned RelGeo Markdown specification. Encode the sectionId path and anchor as one URI segment.',
        'mimeType': 'application/json',
      },
    ];
  }

  Future<McpResourceContent> read(String value) async {
    final uri = _parseUri(value);
    switch (uri.kind) {
      case RelGeoResourceKind.activeDocument:
        final bridge = activeBridge;
        if (bridge == null) {
          throw const McpDispatchException(
            -32001,
            'No active document session is connected',
            category: McpErrorCategory.noSession,
          );
        }
        final snapshot = await bridge.getActiveDocument();
        if (snapshot == null) {
          throw const McpDispatchException(
            -32001,
            'No active document session is connected',
            category: McpErrorCategory.noSession,
          );
        }
        return McpResourceContent(
          uri: uri.value,
          mimeType: 'application/json',
          text: jsonEncode(snapshot.toJson()),
        );
      case RelGeoResourceKind.activeDiagnostics:
        final bridge = activeBridge;
        if (bridge == null) {
          throw const McpDispatchException(
            -32001,
            'No active document session is connected',
            category: McpErrorCategory.noSession,
          );
        }
        final diagnostics = await bridge.getDiagnostics();
        return McpResourceContent(
          uri: uri.value,
          mimeType: 'application/json',
          text: jsonEncode(
            diagnostics.map((diagnostic) => diagnostic.toJson()).toList(),
          ),
        );
      case RelGeoResourceKind.specIndex:
      case RelGeoResourceKind.specRule:
      case RelGeoResourceKind.specSection:
      case RelGeoResourceKind.examplesIndex:
      case RelGeoResourceKind.example:
      case RelGeoResourceKind.diagnosticsCatalog:
        if (specIndex != null && uri.kind == RelGeoResourceKind.specIndex) {
          return McpResourceContent(
            uri: uri.value,
            mimeType: 'application/json',
            text: specIndex!.indexResourceText(),
          );
        }
        if (specIndex != null && uri.kind == RelGeoResourceKind.specSection) {
          late final GetSpecSectionResult section;
          try {
            section = specIndex!.getSection(
              GetSpecSectionInput(
                sectionId: SpecSectionId.parse(uri.id!),
                specVersion: specIndex!.snapshot.specVersion,
              ),
            );
          } on SpecSectionNotFoundException catch (error) {
            throw McpDispatchException(
              -32004,
              error.toString(),
              data: <String, Object?>{'sectionId': uri.id!},
            );
          }
          return McpResourceContent(
            uri: uri.value,
            mimeType: 'application/json',
            text: jsonEncode(section.toJson()),
            provenance: section.section.provenance.isNormative
                ? McpProvenance(
                    source: McpProvenanceSource.spec,
                    sourceUrl: section.section.provenance.sourceUrl,
                    specVersion: section.section.provenance.specVersion,
                    revision: section.section.provenance.revision,
                  )
                : null,
          );
        }
        if (uri.kind == RelGeoResourceKind.diagnosticsCatalog &&
            diagnosticCatalog != null) {
          final catalog = diagnosticCatalog!;
          final cached = cache?.read(
            uri.value,
            specVersion: catalog.specVersion,
            revision: catalog.revision,
            digest: catalog.digest,
          );
          if (cached != null) return cached;
          final content = McpResourceContent(
            uri: uri.value,
            mimeType: 'application/json',
            text: jsonEncode(catalog.toJson()),
            provenance: McpProvenance(
              source: McpProvenanceSource.spec,
              sourceUrl: catalog.sourceUrl,
              specVersion: catalog.specVersion,
              revision: catalog.revision,
              digest: catalog.digest,
            ),
          );
          return cache?.put(
                content,
                specVersion: catalog.specVersion,
                revision: catalog.revision,
                digest: catalog.digest,
                state: 'bundled',
              ) ??
              content;
        }
        final content = _staticResources[uri.value];
        if (content == null) {
          throw McpDispatchException(
            -32004,
            'Resource is not available in the pinned local snapshot',
            data: <String, Object?>{'uri': uri.value},
          );
        }
        return content;
    }
  }

  static RelGeoResourceUri _parseUri(String value) {
    try {
      return RelGeoResourceUri.parse(value);
    } on FormatException catch (error) {
      throw McpDispatchException(
        -32602,
        error.message,
        data: <String, Object?>{'uri': value},
      );
    }
  }

  static String _resourceName(String uri) {
    if (uri.startsWith('relgeo://spec')) return 'RelGeo specification';
    if (uri.startsWith('relgeo://examples')) return 'RelGeo examples';
    if (uri.startsWith('relgeo://diagnostics')) return 'RelGeo diagnostics';
    return 'Active RelGeo document';
  }
}

/// Typed tool dispatcher. It validates raw protocol arguments before invoking
/// an owner callback and serializes only the declared result type.
class RelGeoMcpToolDispatcher {
  const RelGeoMcpToolDispatcher(this.handlers, {this.specIndex});

  final RelGeoMcpToolHandlers? handlers;
  final SpecSectionIndex? specIndex;

  List<Map<String, Object?>> listTools() {
    final tools = <Map<String, Object?>>[
      ...<RelGeoToolContract>[
        if (handlers != null) ...relGeoMvpToolContracts,
        if (specIndex != null) ...relGeoSpecRetrievalToolContracts,
      ].map(
        (contract) => <String, Object?>{
          'name': contract.name,
          'description': contract.description,
          'inputSchema': contract.inputSchema,
        },
      ),
    ];
    if (specIndex != null) {
      tools.insert(0, _capabilitiesTool);
      if (handlers == null) {
        tools.insert(1, _specSearchCompatibilityAliasTool);
      }
    }
    return List<Map<String, Object?>>.unmodifiable(tools);
  }

  static const Map<String, Object?> _capabilitiesTool = <String, Object?>{
    'name': 'relgeo_get_capabilities',
    'description':
        'Report the available tools, resources, pinned spec snapshot, and limitations.',
    'inputSchema': <String, Object?>{
      'type': 'object',
      'additionalProperties': false,
      'properties': <String, Object?>{},
    },
  };

  static const Map<String, Object?>
  _specSearchCompatibilityAliasTool = <String, Object?>{
    'name': 'relgeo_find_syntax',
    'description':
        'Compatibility alias for searching the pinned local RelGeo specification.',
    'inputSchema': <String, Object?>{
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
  };

  Map<String, Object?> capabilityMetadata() {
    final loaded = specIndex != null;
    return <String, Object?>{
      'server': 'relgeo-mcp',
      'mode': 'read-only desktop preview',
      'sourceOfTruth': 'spec/id',
      'tools': listTools().map((tool) => tool['name']).toList(growable: false),
      'resources': <String>[
        if (loaded) ...relGeoSpecRetrievalResourceUris,
        'relgeo://document/active',
        'relgeo://document/active/diagnostics',
      ],
      'specSnapshot': loaded ? specIndex!.snapshot.toJson() : null,
      'specCoverage': loaded ? 'full spec/id Markdown snapshot' : 'unavailable',
      'limitations': <String>[
        'Cannot create or edit drawings.',
        if (!loaded)
          'Full-spec retrieval is unavailable until the host supplies a pinned local Markdown snapshot.',
        'Examples remain illustrative and are not normative rules.',
      ],
    };
  }

  Future<Map<String, Object?>> call(String name, Object? rawArguments) async {
    switch (name) {
      case 'relgeo_search_spec':
        final index = specIndex;
        if (index == null) throw _specIndexUnavailable(name);
        try {
          return index.search(_searchSpec(rawArguments)).toJson();
        } on SpecVersionMismatchException catch (error) {
          throw _versionMismatch(error);
        }
      case 'relgeo_get_spec_section':
        final index = specIndex;
        if (index == null) throw _specIndexUnavailable(name);
        try {
          return index.getSection(_getSpecSection(rawArguments)).toJson();
        } on SpecSectionNotFoundException catch (error) {
          throw _sectionNotFound(error);
        } on SpecVersionMismatchException catch (error) {
          throw _versionMismatch(error);
        }
      case 'relgeo_get_capabilities':
        _requireNoArguments(rawArguments, name);
        return capabilityMetadata();
      case 'relgeo_find_syntax':
        if (specIndex != null) {
          try {
            return specIndex!.search(_searchSpec(rawArguments)).toJson();
          } on SpecVersionMismatchException catch (error) {
            throw _versionMismatch(error);
          }
        }
        return (await _invokeOwner(
          name,
          () => _requireHandlers(name).findSyntax(_findSyntax(rawArguments)),
        )).toJson();
      case 'relgeo_get_syntax_rule':
        return (await _invokeOwner(
          name,
          () => _requireHandlers(
            name,
          ).getSyntaxRule(_getSyntaxRule(rawArguments)),
        )).toJson();
      case 'relgeo_get_examples':
        final examplesInput = _getExamples(rawArguments);
        final examplesResult = await _invokeOwner(
          name,
          () => _requireHandlers(name).getExamples(examplesInput),
        );
        _guardExamples(examplesInput, examplesResult);
        return _rankExamples(examplesInput, examplesResult).toJson();
      case 'relgeo_complete_source':
        final completeInput = _completeSource(rawArguments);
        final completeResult = await _invokeOwner(
          name,
          () => _requireHandlers(name).completeSource(completeInput),
        );
        _guardCompletion(completeInput, completeResult);
        return completeResult
            .withIdentityIfMissing(completeInput.identity)
            .toJson();
      case 'relgeo_validate_source':
        final validateInput = _validateSource(rawArguments);
        final validateResult = await _invokeOwner(
          name,
          () => _requireHandlers(name).validateSource(validateInput),
        );
        _guardValidation(validateInput, validateResult);
        return validateResult
            .withIdentityIfMissing(validateInput.identity)
            .toJson();
      case 'relgeo_explain_diagnostic':
        final explanationInput = _explainDiagnostic(rawArguments);
        final explanationResult = await _invokeOwner(
          name,
          () => _requireHandlers(name).explainDiagnostic(explanationInput),
        );
        _guardExplanation(explanationInput, explanationResult);
        return explanationResult.toJson();
      case 'relgeo_render_source':
        final renderInput = _renderSource(rawArguments);
        final renderResult = await _invokeOwner(
          name,
          () => _requireHandlers(name).renderSource(renderInput),
        );
        _guardRender(renderInput, renderResult);
        return renderResult
            .withSheetIdIfMissing(renderInput.sheetId)
            .withViewIdIfMissing(renderInput.viewId)
            .toJson();
      default:
        throw McpDispatchException(
          -32601,
          'Unknown RelGeo tool: $name',
          data: <String, Object?>{'name': name},
        );
    }
  }

  static ExamplesResult _rankExamples(
    GetExamplesInput input,
    ExamplesResult result,
  ) {
    final ranked = List<ExampleResult>.of(result.examples);
    final queryTerms = _exampleQueryTerms(input);
    ranked.sort((left, right) {
      final relevance = _exampleRelevance(
        right,
        queryTerms,
      ).compareTo(_exampleRelevance(left, queryTerms));
      if (relevance != 0) return relevance;

      final size = left.source.length.compareTo(right.source.length);
      if (size != 0) return size;

      final title = left.title.compareTo(right.title);
      if (title != 0) return title;
      return left.exampleId.compareTo(right.exampleId);
    });
    return ExamplesResult(examples: List<ExampleResult>.unmodifiable(ranked));
  }

  static List<String> _exampleQueryTerms(GetExamplesInput input) {
    final value = input.exampleId ?? input.query;
    if (value == null) return const <String>[];
    return value
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9_]+'))
        .where((term) => term.isNotEmpty)
        .toSet()
        .toList(growable: false);
  }

  static int _exampleRelevance(ExampleResult example, List<String> terms) {
    if (terms.isEmpty) return 0;
    final id = example.exampleId.toLowerCase();
    final title = example.title.toLowerCase();
    final description = example.description?.toLowerCase() ?? '';
    final source = example.source.toLowerCase();
    var score = 0;
    for (final term in terms) {
      if (id == term) {
        score += 8;
      } else if (id.contains(term)) {
        score += 5;
      }
      if (title.contains(term)) score += 4;
      if (description.contains(term)) score += 2;
      if (source.contains(term)) score += 1;
    }
    return score;
  }

  static void _guardExamples(GetExamplesInput input, ExamplesResult result) {
    if (result.examples.length > input.maxResults) {
      throw _ownerBoundsError(
        'getExamples returned more than maxResults',
        maximum: input.maxResults,
      );
    }
    for (final example in result.examples) {
      if (example.source.length > McpReadOnlyBounds.maxExampleSourceCodeUnits) {
        throw _ownerBoundsError(
          'getExamples returned an example source that is too large',
          maximum: McpReadOnlyBounds.maxExampleSourceCodeUnits,
        );
      }
      _guardProvenance(example.provenance, input.specVersion);
      if (example.validationProvenance != null) {
        _guardProvenance(example.validationProvenance!, input.specVersion);
      }
      if (example.semanticallyValid == false) {
        throw _ownerContractError(
          'getExamples returned an example that failed semantic validation',
        );
      }
    }
  }

  static void _guardCompletion(
    CompleteSourceInput input,
    CompletionResult result,
  ) {
    if (result.items.length > input.maxResults) {
      throw _ownerBoundsError(
        'completeSource returned more than maxResults',
        maximum: input.maxResults,
      );
    }
    if (input.identity != null && result.identity != null) {
      _guardLanguageServiceIdentity(input.identity!, result.identity!);
    }
    for (final item in result.items) {
      if (item.label.isEmpty || item.insertText.isEmpty) {
        throw _ownerContractError(
          'completeSource returned a proposal without label or insertText',
        );
      }
      for (final provenance in item.basedOn) {
        _guardProvenance(provenance, input.specVersion);
      }
      if (item.label.length > McpReadOnlyBounds.maxCompletionLabelCodeUnits ||
          item.insertText.length >
              McpReadOnlyBounds.maxCompletionInsertTextCodeUnits ||
          (item.documentation?.length ?? 0) >
              McpReadOnlyBounds.maxCompletionDocumentationCodeUnits) {
        throw _ownerBoundsError(
          'completeSource returned oversized proposal content',
          maximum: McpReadOnlyBounds.maxCompletionDocumentationCodeUnits,
        );
      }
    }
  }

  static void _guardValidation(
    ValidateSourceInput input,
    ValidationResult result,
  ) {
    if (result.source != input.source ||
        result.sourceKind != input.sourceKind) {
      throw _ownerContractError(
        'validateSource must preserve source and sourceKind',
      );
    }
    if (result.specVersion != input.specVersion) {
      throw _ownerContractError(
        'validateSource returned a different specVersion',
      );
    }
    if (input.identity != null && result.identity != null) {
      _guardLanguageServiceIdentity(input.identity!, result.identity!);
    }
    if (result.diagnostics.length > McpReadOnlyBounds.maxDiagnosticCount) {
      throw _ownerBoundsError(
        'validateSource returned too many diagnostics',
        maximum: McpReadOnlyBounds.maxDiagnosticCount,
      );
    }
    _guardProvenance(result.provenance, input.specVersion);
    for (final diagnostic in result.diagnostics) {
      if (diagnostic.message.length > McpReadOnlyBounds.maxSourceCodeUnits) {
        throw _ownerBoundsError(
          'validateSource returned an oversized diagnostic message',
          maximum: McpReadOnlyBounds.maxSourceCodeUnits,
        );
      }
      final provenance = diagnostic.provenance;
      if (provenance != null) _guardProvenance(provenance, input.specVersion);
    }
  }

  static void _guardExplanation(
    ExplainDiagnosticInput input,
    DiagnosticExplanationResult result,
  ) {
    final provenance = result.documentation.provenance;
    if (provenance.specVersion != input.specVersion) {
      throw _ownerContractError(
        'explainDiagnostic returned a different specVersion',
      );
    }
    if (result.documentation.content.length >
        McpReadOnlyBounds.maxExampleSourceCodeUnits) {
      throw _ownerBoundsError(
        'explainDiagnostic returned oversized documentation',
        maximum: McpReadOnlyBounds.maxExampleSourceCodeUnits,
      );
    }
    if (result.code != null && result.code != input.code) {
      throw _ownerContractError(
        'explainDiagnostic returned a different diagnostic code',
      );
    }
  }

  static void _guardRender(RenderSourceInput input, RenderResult result) {
    if (result.format != input.format) {
      throw _ownerContractError('renderSource returned a different format');
    }
    if (input.sheetId != null &&
        result.sheetId != null &&
        result.sheetId != input.sheetId) {
      throw _ownerContractError(
        'renderSource returned a different sheet target',
      );
    }
    if (input.viewId != null &&
        result.viewId != null &&
        result.viewId != input.viewId) {
      throw _ownerContractError(
        'renderSource returned a different view target',
      );
    }
    if (result.content.length > McpReadOnlyBounds.maxRenderedCodeUnits) {
      throw _ownerBoundsError(
        'renderSource returned oversized SVG content',
        maximum: McpReadOnlyBounds.maxRenderedCodeUnits,
      );
    }
    _guardProvenance(result.provenance, input.specVersion);
  }

  static void _guardProvenance(McpProvenance value, String specVersion) {
    if (value.specVersion != specVersion || value.revision.isEmpty) {
      throw _ownerContractError(
        'owner result provenance does not match the requested spec revision',
      );
    }
  }

  static void _guardLanguageServiceIdentity(
    McpLanguageServiceIdentity requested,
    McpLanguageServiceIdentity returned,
  ) {
    if (requested.documentId != returned.documentId ||
        requested.version != returned.version ||
        requested.requestId != returned.requestId ||
        requested.specVersion != returned.specVersion ||
        requested.sourceRevision != returned.sourceRevision ||
        requested.protocolVersion != returned.protocolVersion ||
        requested.positionEncoding != returned.positionEncoding) {
      throw _ownerContractError(
        'owner result identity does not match the requested document context',
      );
    }
  }

  static McpDispatchException _ownerContractError(String message) =>
      McpDispatchException(
        -32005,
        message,
        category: McpErrorCategory.ownerContract,
        data: <String, Object?>{'category': 'owner-contract'},
      );

  static Future<T> _invokeOwner<T>(
    String tool,
    FutureOr<T> Function() callback,
  ) async {
    try {
      return await callback();
    } on McpDispatchException {
      rethrow;
    } catch (_) {
      throw McpDispatchException(
        -32006,
        'Owner implementation failed for $tool',
        category: McpErrorCategory.ownerFailure,
        data: <String, Object?>{'category': 'owner-failure', 'tool': tool},
      );
    }
  }

  static McpDispatchException _ownerBoundsError(
    String message, {
    required int maximum,
  }) => McpDispatchException(
    -32005,
    message,
    category: McpErrorCategory.ownerBounds,
    data: <String, Object?>{'category': 'owner-bounds', 'maximum': maximum},
  );

  static McpDispatchException _specIndexUnavailable(String tool) =>
      McpDispatchException(
        -32001,
        'Full RelGeo spec snapshot is unavailable for $tool',
        category: McpErrorCategory.unavailable,
        data: <String, Object?>{
          'tool': tool,
          'sourceOfTruth': 'spec/id',
          'required': 'pinned local Markdown snapshot',
        },
      );

  RelGeoMcpToolHandlers _requireHandlers(String tool) {
    final value = handlers;
    if (value != null) return value;
    throw McpDispatchException(
      -32001,
      'RelGeo tool implementation is unavailable for $tool',
      category: McpErrorCategory.unavailable,
    );
  }

  static McpDispatchException _versionMismatch(
    SpecVersionMismatchException error,
  ) => McpDispatchException(
    -32602,
    error.toString(),
    category: McpErrorCategory.unsupportedSpecVersion,
    data: <String, Object?>{
      'diagnosticCode': relGeoUnsupportedSpecVersionCode,
      'requestedSpecVersion': error.requested,
      'availableSpecVersion': error.available,
    },
  );

  static McpDispatchException _sectionNotFound(
    SpecSectionNotFoundException error,
  ) => McpDispatchException(
    -32004,
    error.toString(),
    category: McpErrorCategory.notFound,
    data: <String, Object?>{'sectionId': error.sectionId},
  );

  static void _requireNoArguments(Object? raw, String tool) {
    if (raw is! Map || raw.isEmpty) return;
    throw McpDispatchException(-32602, '$tool does not accept arguments');
  }

  static SearchSpecInput _searchSpec(Object? raw) {
    final args = _arguments(raw, 'relgeo_search_spec');
    _rejectUnknown(args, const <String>{'query', 'specVersion', 'maxResults'});
    final query = _requiredString(args, 'query');
    if (query.length > 512) {
      throw const McpDispatchException(
        -32602,
        'query exceeds the 512 character limit',
      );
    }
    return SearchSpecInput(
      query: query,
      specVersion: _optionalVersion(args),
      maxResults: _optionalInt(args, 'maxResults', 8, 1, 32),
    );
  }

  static GetSpecSectionInput _getSpecSection(Object? raw) {
    final args = _arguments(raw, 'relgeo_get_spec_section');
    _rejectUnknown(args, const <String>{'sectionId', 'specVersion'});
    final value = _requiredString(args, 'sectionId');
    late final SpecSectionId sectionId;
    try {
      sectionId = SpecSectionId.parse(value);
    } on FormatException catch (error) {
      throw McpDispatchException(-32602, error.message);
    }
    return GetSpecSectionInput(
      sectionId: sectionId,
      specVersion: _optionalVersion(args),
    );
  }

  static FindSyntaxInput _findSyntax(Object? raw) {
    final args = _arguments(raw, 'relgeo_find_syntax');
    _rejectUnknown(args, const <String>{'query', 'specVersion', 'maxResults'});
    return FindSyntaxInput(
      query: _requiredString(args, 'query'),
      specVersion: _optionalVersion(args),
      maxResults: _optionalInt(args, 'maxResults', 8, 1, 32),
    );
  }

  static GetSyntaxRuleInput _getSyntaxRule(Object? raw) {
    final args = _arguments(raw, 'relgeo_get_syntax_rule');
    _rejectUnknown(args, const <String>{'ruleId', 'specVersion'});
    return GetSyntaxRuleInput(
      ruleId: _requiredString(args, 'ruleId'),
      specVersion: _optionalVersion(args),
    );
  }

  static GetExamplesInput _getExamples(Object? raw) {
    final args = _arguments(raw, 'relgeo_get_examples');
    _rejectUnknown(args, const <String>{
      'query',
      'exampleId',
      'specVersion',
      'maxResults',
    });
    final query = _optionalString(args, 'query');
    final exampleId = _optionalString(args, 'exampleId');
    if (query == null && exampleId == null) {
      throw const McpDispatchException(
        -32602,
        'relgeo_get_examples requires query or exampleId',
      );
    }
    return GetExamplesInput(
      query: query,
      exampleId: exampleId,
      specVersion: _optionalVersion(args),
      maxResults: _optionalInt(args, 'maxResults', 6, 1, 24),
    );
  }

  static CompleteSourceInput _completeSource(Object? raw) {
    final args = _arguments(raw, 'relgeo_complete_source');
    _rejectUnknown(args, const <String>{
      'source',
      'position',
      'specVersion',
      'maxResults',
      'identity',
    });
    final position = _object(args, 'position');
    _rejectUnknown(position, const <String>{'line', 'character'});
    return CompleteSourceInput(
      source: _requiredBoundedString(
        args,
        'source',
        McpReadOnlyBounds.maxSourceCodeUnits,
      ),
      position: TextPosition(
        line: _requiredInt(position, 'line', 0),
        character: _requiredInt(position, 'character', 0),
      ),
      specVersion: _optionalVersion(args),
      maxResults: _optionalInt(args, 'maxResults', 32, 1, 64),
      identity: _languageServiceIdentity(
        args,
        specVersion: _optionalVersion(args),
      ),
    );
  }

  static ValidateSourceInput _validateSource(Object? raw) {
    final args = _arguments(raw, 'relgeo_validate_source');
    _rejectUnknown(args, const <String>{
      'source',
      'sourceKind',
      'specVersion',
      'validationTarget',
      'includeInfo',
      'identity',
    });
    final kind = _optionalString(args, 'sourceKind') ?? 'input';
    final sourceKind = SourceArtifactKind.values.where(
      (item) => item.name == kind,
    );
    if (sourceKind.isEmpty) {
      throw McpDispatchException(
        -32602,
        'sourceKind must be input, proposal, or activeDocument',
        data: <String, Object?>{'sourceKind': kind},
      );
    }
    final includeInfo = args['includeInfo'];
    if (includeInfo != null && includeInfo is! bool) {
      throw const McpDispatchException(-32602, 'includeInfo must be a boolean');
    }
    final validationTargetValue =
        _optionalString(args, 'validationTarget') ?? 'structural';
    final validationTarget = McpValidationTarget.values.where(
      (item) => item.wireValue == validationTargetValue,
    );
    if (validationTarget.isEmpty) {
      throw McpDispatchException(
        -32602,
        'validationTarget must be structural, semantic, or resolve-ready',
        category: McpErrorCategory.invalidRequest,
        data: <String, Object?>{'validationTarget': validationTargetValue},
      );
    }
    return ValidateSourceInput(
      source: _requiredBoundedString(
        args,
        'source',
        McpReadOnlyBounds.maxSourceCodeUnits,
      ),
      sourceKind: sourceKind.first,
      specVersion: _optionalVersion(args),
      validationTarget: validationTarget.first,
      includeInfo: includeInfo as bool? ?? false,
      identity: _languageServiceIdentity(
        args,
        specVersion: _optionalVersion(args),
      ),
    );
  }

  static ExplainDiagnosticInput _explainDiagnostic(Object? raw) {
    final args = _arguments(raw, 'relgeo_explain_diagnostic');
    _rejectUnknown(args, const <String>{'code', 'message', 'specVersion'});
    return ExplainDiagnosticInput(
      code: _requiredString(args, 'code'),
      message: _optionalString(args, 'message'),
      specVersion: _optionalVersion(args),
    );
  }

  static RenderSourceInput _renderSource(Object? raw) {
    final args = _arguments(raw, 'relgeo_render_source');
    _rejectUnknown(args, const <String>{
      'source',
      'format',
      'sheetId',
      'viewId',
      'sourceKind',
      'identity',
      'specVersion',
    });
    final format = _optionalString(args, 'format') ?? 'svg';
    if (format != 'svg') {
      throw McpDispatchException(
        -32602,
        'format must be svg',
        data: <String, Object?>{'format': format},
      );
    }
    final kind = _optionalString(args, 'sourceKind') ?? 'input';
    final sourceKinds = SourceArtifactKind.values.where(
      (item) => item.name == kind,
    );
    if (sourceKinds.isEmpty) {
      throw McpDispatchException(
        -32602,
        'sourceKind must be input, proposal, or activeDocument',
        data: <String, Object?>{'sourceKind': kind},
      );
    }
    final specVersion = _optionalVersion(args);
    return RenderSourceInput(
      source: _requiredBoundedString(
        args,
        'source',
        McpReadOnlyBounds.maxSourceCodeUnits,
      ),
      format: RenderFormat.svg,
      sheetId: _optionalString(args, 'sheetId'),
      viewId: _optionalString(args, 'viewId'),
      sourceKind: sourceKinds.first,
      identity: _languageServiceIdentity(args, specVersion: specVersion),
      specVersion: specVersion,
    );
  }

  static Map<String, Object?> _arguments(Object? raw, String tool) {
    if (raw is! Map) {
      throw McpDispatchException(
        -32602,
        'Arguments for $tool must be an object',
      );
    }
    if (raw.keys.any((key) => key is! String)) {
      throw McpDispatchException(
        -32602,
        'Arguments for $tool must use string keys',
      );
    }
    return <String, Object?>{
      for (final entry in raw.entries) entry.key as String: entry.value,
    };
  }

  static Map<String, Object?> _object(Map<String, Object?> args, String key) {
    final value = args[key];
    if (value is! Map) {
      throw McpDispatchException(-32602, '$key must be an object');
    }
    if (value.keys.any((item) => item is! String)) {
      throw McpDispatchException(-32602, '$key must use string keys');
    }
    return <String, Object?>{
      for (final entry in value.entries) entry.key as String: entry.value,
    };
  }

  static void _rejectUnknown(Map<String, Object?> args, Set<String> allowed) {
    final unknown = args.keys.where((key) => !allowed.contains(key)).toList();
    if (unknown.isNotEmpty) {
      throw McpDispatchException(
        -32602,
        'Unknown argument: ${unknown.first}',
        data: <String, Object?>{'unknown': unknown},
      );
    }
  }

  static String _requiredString(Map<String, Object?> args, String key) {
    final value = args[key];
    if (value is! String || value.isEmpty) {
      throw McpDispatchException(-32602, '$key must be a non-empty string');
    }
    return value;
  }

  static String _requiredBoundedString(
    Map<String, Object?> args,
    String key,
    int maximum,
  ) {
    final value = _requiredString(args, key);
    if (value.length > maximum) {
      throw McpDispatchException(
        -32602,
        '$key exceeds the $maximum code-unit limit',
        data: <String, Object?>{'maximumCodeUnits': maximum},
      );
    }
    return value;
  }

  static String? _optionalString(Map<String, Object?> args, String key) {
    final value = args[key];
    if (value == null) return null;
    if (value is! String || value.isEmpty) {
      throw McpDispatchException(
        -32602,
        '$key must be a non-empty string when provided',
      );
    }
    return value;
  }

  static String _optionalVersion(Map<String, Object?> args) {
    final version =
        _optionalString(args, 'specVersion') ?? relGeoMvpSpecVersion;
    if (version != relGeoMvpSpecVersion) {
      throw McpDispatchException(
        -32602,
        'Unsupported RelGeo spec version: $version',
        category: McpErrorCategory.unsupportedSpecVersion,
        data: <String, Object?>{
          'diagnosticCode': relGeoUnsupportedSpecVersionCode,
          'requestedSpecVersion': version,
          'availableSpecVersion': relGeoMvpSpecVersion,
          'supportClass': classifyMcpSpecVersion(version).name,
        },
      );
    }
    return version;
  }

  static McpLanguageServiceIdentity? _languageServiceIdentity(
    Map<String, Object?> args, {
    required String specVersion,
  }) {
    if (args['identity'] == null) return null;
    final identity = _object(args, 'identity');
    _rejectUnknown(identity, const <String>{
      'documentId',
      'version',
      'requestId',
      'specVersion',
      'sourceRevision',
      'protocolVersion',
      'positionEncoding',
    });
    final identitySpecVersion =
        _optionalString(identity, 'specVersion') ?? specVersion;
    final protocolVersion =
        _optionalString(identity, 'protocolVersion') ??
        relGeoLanguageServiceProtocolVersion;
    final positionEncoding =
        _optionalString(identity, 'positionEncoding') ?? relGeoPositionEncoding;
    if (identitySpecVersion != specVersion) {
      throw McpDispatchException(
        -32602,
        'identity.specVersion must match the request specVersion',
        category: McpErrorCategory.invalidRequest,
        data: <String, Object?>{
          'requestedSpecVersion': specVersion,
          'identitySpecVersion': identitySpecVersion,
        },
      );
    }
    if (protocolVersion != relGeoLanguageServiceProtocolVersion) {
      throw McpDispatchException(
        -32602,
        'Unsupported language-service protocol version: $protocolVersion',
        category: McpErrorCategory.unsupportedProtocolVersion,
        data: <String, Object?>{
          'requested': protocolVersion,
          'supported': <String>[relGeoLanguageServiceProtocolVersion],
        },
      );
    }
    if (positionEncoding != relGeoPositionEncoding) {
      throw McpDispatchException(
        -32602,
        'Unsupported position encoding: $positionEncoding',
        category: McpErrorCategory.invalidRequest,
        data: <String, Object?>{
          'requested': positionEncoding,
          'supported': relGeoPositionEncoding,
        },
      );
    }
    return McpLanguageServiceIdentity(
      documentId: _requiredString(identity, 'documentId'),
      version: _requiredInt(identity, 'version', 0),
      requestId: _requiredString(identity, 'requestId'),
      specVersion: identitySpecVersion,
      sourceRevision: _optionalString(identity, 'sourceRevision'),
      protocolVersion: protocolVersion,
      positionEncoding: positionEncoding,
    );
  }

  static int _optionalInt(
    Map<String, Object?> args,
    String key,
    int fallback,
    int minimum,
    int maximum,
  ) {
    final value = args[key];
    if (value == null) return fallback;
    if (value is! int || value < minimum || value > maximum) {
      throw McpDispatchException(
        -32602,
        '$key must be an integer between $minimum and $maximum',
      );
    }
    return value;
  }

  static int _requiredInt(Map<String, Object?> args, String key, int minimum) {
    final value = args[key];
    if (value is! int || value < minimum) {
      throw McpDispatchException(
        -32602,
        '$key must be an integer greater than or equal to $minimum',
      );
    }
    return value;
  }
}

/// Transport-independent JSON-RPC router for the typed RelGeo adapter.
///
/// A stdio or HTTP host can frame messages around this router without
/// duplicating initialization, discovery, validation, or resource semantics.
/// The router deliberately has no socket, filesystem, or process dependency.
class RelGeoMcpJsonRpcRouter {
  RelGeoMcpJsonRpcRouter({
    this.dispatcher,
    this.activeBridge,
    this.allowDocumentEdits = false,
    required this.resources,
  });

  static const protocolVersion = '2025-11-25';
  static const supportedProtocolVersions = <String>[
    protocolVersion,
    '2025-06-18',
  ];

  final RelGeoMcpToolDispatcher? dispatcher;
  final RelGeoAgentBridge? activeBridge;
  final bool allowDocumentEdits;
  final RelGeoMcpResourceStore resources;
  bool _initialized = false;
  String? _negotiatedProtocolVersion;
  final McpRequestCancellationRegistry _cancellations =
      McpRequestCancellationRegistry();

  bool get initialized => _initialized;
  String? get negotiatedProtocolVersion => _negotiatedProtocolVersion;

  /// Cancels work that cannot safely outlive the server/session boundary.
  void cancelPendingRequests([String reason = 'MCP server stopped']) {
    _cancellations.cancelAll(reason);
  }

  void cancelRequest(
    Object? requestId, [
    String reason = 'MCP client disconnected',
  ]) {
    _cancellations.cancel(requestId, reason);
  }

  Future<Map<String, Object?>?> handle(Map<String, Object?> message) async {
    final hasId = message.containsKey('id');
    final id = message['id'];
    final method = message['method'];
    if (method is! String || method.isEmpty) {
      return _response(
        hasId,
        id,
        error: const McpDispatchException(-32600, 'Invalid Request'),
      );
    }

    if (method == 'notifications/initialized' ||
        method == 'notifications/cancelled') {
      if (method == 'notifications/initialized') {
        _initialized = true;
      } else {
        final params = message['params'];
        if (params is Map) {
          _cancellations.cancel(
            params['requestId'],
            params['reason'] is String
                ? params['reason'] as String
                : 'Request cancelled',
          );
        }
      }
      return null;
    }

    if (method == 'initialize') {
      late final Map<String, Object?> params;
      try {
        params = _params(message);
      } on McpDispatchException catch (error) {
        return _response(hasId, id, error: error);
      }
      final requested = params['protocolVersion'];
      if (requested != null && requested is! String) {
        return _response(
          hasId,
          id,
          error: const McpDispatchException(
            -32602,
            'protocolVersion must be a string',
          ),
        );
      }
      if (requested is String &&
          !supportedProtocolVersions.contains(requested)) {
        return _response(
          hasId,
          id,
          error: McpDispatchException(
            -32602,
            'Unsupported protocol version',
            category: McpErrorCategory.unsupportedProtocolVersion,
            data: <String, Object?>{
              'supported': supportedProtocolVersions,
              'requested': requested,
            },
          ),
        );
      }
      _negotiatedProtocolVersion = requested is String
          ? requested
          : protocolVersion;
      return _response(
        hasId,
        id,
        result: <String, Object?>{
          'protocolVersion': _negotiatedProtocolVersion!,
          if (activeBridge != null)
            'instructions': allowDocumentEdits
                ? 'RelGeo MCP is connected to the active desktop document. For syntax and how-to questions, search the bundled full spec and retrieve the complete normative section before answering. Use relgeo_get_examples only as an illustration. Use relgeo_apply_document_edit only when the user explicitly asks to create or change the active drawing; use the latest document ID and revision, make one bounded patch, and report the result. Edits are undoable and are not saved automatically.'
                : 'RelGeo MCP is a read-only desktop connection. For syntax and how-to questions, search the bundled full spec and retrieve the complete normative section before answering. Use relgeo_get_examples only as an illustration. Use relgeo_get_active_document to inspect the open document. Document edits are disabled until the user enables them in the RelGeo MCP dialog.',
          'capabilities': <String, Object?>{
            'tools': <String, Object?>{'listChanged': false},
            'resources': <String, Object?>{
              'subscribe': false,
              'listChanged': false,
            },
          },
          'serverInfo': <String, Object?>{
            'name': 'relgeo-mcp',
            'version': '0.1.0',
          },
        },
      );
    }

    if (!_initialized) {
      return _response(
        hasId,
        id,
        error: const McpDispatchException(
          -32002,
          'Server not initialized',
          category: McpErrorCategory.notInitialized,
        ),
      );
    }

    final cancellation = _cancellations.begin(id);
    try {
      switch (method) {
        case 'tools/list':
          final toolDispatcher = dispatcher;
          final exposeDesktopExamples =
              activeBridge != null &&
              (toolDispatcher == null || toolDispatcher.handlers == null);
          return _response(
            hasId,
            id,
            result: <String, Object?>{
              'tools': toolDispatcher == null
                  ? (activeBridge == null
                        ? const <Object?>[]
                        : <Map<String, Object?>>[
                            _capabilitiesTool,
                            _findSyntaxTool,
                            _getSyntaxRuleTool,
                            _examplesTool,
                            ..._activeDocumentTools,
                            if (activeBridge != null) _reviewProposedPatchTool,
                            if (allowDocumentEdits) _applyDocumentEditTool,
                          ])
                  : <Map<String, Object?>>[
                      ...toolDispatcher.listTools(),
                      if (exposeDesktopExamples) _examplesTool,
                      if (activeBridge != null) ..._activeDocumentTools,
                      if (activeBridge != null) _reviewProposedPatchTool,
                      if (activeBridge != null && allowDocumentEdits)
                        _applyDocumentEditTool,
                    ],
            },
          );
        case 'tools/call':
          final toolDispatcher = dispatcher;
          if (toolDispatcher == null && activeBridge == null) {
            throw const McpDispatchException(
              -32601,
              'No RelGeo tools are enabled by this server',
            );
          }
          final params = _requiredParams(message, hasId, id);
          final name = params['name'];
          if (name is! String || name.isEmpty) {
            throw const McpDispatchException(
              -32602,
              'tools/call requires a non-empty name',
            );
          }
          late final Map<String, Object?> output;
          if (toolDispatcher == null && name == 'relgeo_get_capabilities') {
            _requireNoArguments(params['arguments'], 'relgeo_get_capabilities');
            output = <String, Object?>{
              ..._capabilities,
              'mode': allowDocumentEdits
                  ? 'desktop connected with document edits enabled'
                  : 'read-only desktop connection',
              'tools': <Map<String, String>>[
                ...(_capabilities['tools'] as List<Map<String, String>>),
                <String, String>{
                  'name': 'relgeo_review_proposed_patch',
                  'description':
                      'Review one bounded patch without changing the active document.',
                },
                if (allowDocumentEdits)
                  <String, String>{
                    'name': 'relgeo_apply_document_edit',
                    'description':
                        'Apply one bounded, undoable patch to the active document.',
                  },
              ],
              'limitations': <String>[
                ...(_capabilities['limitations'] as List<String>).where(
                  (item) => item != 'Cannot create or edit drawings.',
                ),
                if (!allowDocumentEdits)
                  'Document edits are disabled until explicitly enabled in the desktop MCP dialog.',
                'Document changes apply only to the active source, are undoable, and are never saved automatically.',
              ],
            };
          } else if (toolDispatcher == null &&
              name == 'relgeo_find_syntax' &&
              activeBridge != null) {
            output = _findDesktopSyntax(params['arguments']);
          } else if (toolDispatcher == null &&
              name == 'relgeo_get_syntax_rule' &&
              activeBridge != null) {
            output = _getDesktopSyntaxRule(params['arguments']);
          } else if (toolDispatcher == null &&
              name == 'relgeo_get_examples' &&
              activeBridge != null) {
            output = _getDesktopExamples(params['arguments']);
          } else if (name == 'relgeo_review_proposed_patch' &&
              activeBridge != null) {
            output = await _reviewDesktopDocumentEdit(params['arguments']);
          } else if (name == 'relgeo_apply_document_edit' &&
              activeBridge != null &&
              allowDocumentEdits) {
            output = await _applyDesktopDocumentEdit(
              params['arguments'],
              cancellation: cancellation,
            );
          } else if (name == 'relgeo_get_examples' &&
              activeBridge != null &&
              (toolDispatcher == null || toolDispatcher.handlers == null)) {
            output = _getDesktopExamples(params['arguments']);
          } else if (name == 'relgeo_get_capabilities' &&
              toolDispatcher != null) {
            final metadata = toolDispatcher.capabilityMetadata();
            if (toolDispatcher.handlers == null && activeBridge != null) {
              final toolNames = <Object?>[
                ...(metadata['tools'] as List<Object?>),
                'relgeo_get_examples',
                'relgeo_review_proposed_patch',
                if (allowDocumentEdits) 'relgeo_apply_document_edit',
              ];
              output = <String, Object?>{
                ...metadata,
                'mode': allowDocumentEdits
                    ? 'desktop connected with document edits enabled'
                    : 'read-only desktop connection',
                'tools': toolNames,
                'limitations': <String>[
                  ...(metadata['limitations'] as List<String>).where(
                    (item) => item != 'Cannot create or edit drawings.',
                  ),
                  if (!allowDocumentEdits)
                    'Document edits are disabled until explicitly enabled in the desktop MCP dialog.',
                  'Edits apply only to the active document, are bounded and undoable, and are never saved automatically.',
                ],
              };
            } else {
              output = metadata;
            }
          } else if (name == 'relgeo_get_active_document' &&
              activeBridge != null) {
            _requireNoArguments(
              params['arguments'],
              'relgeo_get_active_document',
            );
            final bridge = activeBridge!;
            final snapshot = await bridge.getActiveDocument();
            if (snapshot == null) {
              throw const McpDispatchException(
                -32001,
                'No active document session is connected',
                category: McpErrorCategory.noSession,
              );
            }
            output = snapshot.toJson();
          } else if (toolDispatcher != null) {
            output = await toolDispatcher.call(name, params['arguments']);
          } else {
            _requireNoArguments(
              params['arguments'],
              'relgeo_get_active_document',
            );
            if (name != 'relgeo_get_active_document') {
              throw McpDispatchException(
                -32601,
                'Unknown RelGeo tool: $name',
                data: <String, Object?>{'name': name},
              );
            }
            final snapshot = await activeBridge!.getActiveDocument();
            if (snapshot == null) {
              throw const McpDispatchException(
                -32001,
                'No active document session is connected',
                category: McpErrorCategory.noSession,
              );
            }
            output = snapshot.toJson();
          }
          cancellation?.throwIfCancelled();
          return _response(
            hasId,
            id,
            result: <String, Object?>{
              'content': <Object?>[
                <String, Object?>{'type': 'text', 'text': jsonEncode(output)},
              ],
              'structuredContent': output,
              'isError': false,
            },
          );
        case 'resources/list':
          return _response(
            hasId,
            id,
            result: <String, Object?>{
              'resources': resources.listResources(includeUnavailable: false),
            },
          );
        case 'resources/templates/list':
          return _response(
            hasId,
            id,
            result: <String, Object?>{
              'resourceTemplates': resources.listResourceTemplates(),
            },
          );
        case 'resources/read':
          final params = _requiredParams(message, hasId, id);
          final uri = params['uri'];
          if (uri is! String || uri.isEmpty) {
            throw const McpDispatchException(
              -32602,
              'resources/read requires a non-empty uri',
            );
          }
          final content = await resources.read(uri);
          cancellation?.throwIfCancelled();
          return _response(
            hasId,
            id,
            result: <String, Object?>{
              'contents': <Object?>[content.toJson()],
            },
          );
        default:
          throw McpDispatchException(
            -32601,
            'Method not found: $method',
            data: <String, Object?>{'method': method},
          );
      }
    } on McpRequestCancelledException catch (error) {
      return _response(
        hasId,
        id,
        error: McpDispatchException(
          -32800,
          error.message,
          category: McpErrorCategory.cancelled,
          data: <String, Object?>{'category': 'request-cancelled'},
        ),
      );
    } on McpDispatchException catch (error) {
      return _response(hasId, id, error: error);
    } finally {
      _cancellations.finish(id);
    }
  }

  static const List<Map<String, Object?>>
  _activeDocumentTools = <Map<String, Object?>>[
    <String, Object?>{
      'name': 'relgeo_get_active_document',
      'description':
          'Read the active RelGeo source, identity, revision, and dirty state. This tool never changes the document.',
      'inputSchema': <String, Object?>{
        'type': 'object',
        'additionalProperties': false,
        'properties': <String, Object?>{},
      },
    },
  ];

  static const Map<String, Object?>
  _reviewProposedPatchTool = <String, Object?>{
    'name': 'relgeo_review_proposed_patch',
    'description':
        'Validate one bounded patch against the active document without changing it.',
    'inputSchema': <String, Object?>{
      'type': 'object',
      'additionalProperties': false,
      'required': <String>[
        'baseDocumentId',
        'baseRevision',
        'summary',
        'edits',
      ],
      'properties': <String, Object?>{
        'baseDocumentId': <String, Object?>{'type': 'string', 'minLength': 1},
        'baseRevision': <String, Object?>{'type': 'integer', 'minimum': 0},
        'summary': <String, Object?>{
          'type': 'string',
          'minLength': 1,
          'maxLength': DocumentEditBounds.maxSummaryCodeUnits,
        },
        'rationale': <String, Object?>{'type': 'string'},
        'edits': <String, Object?>{
          'type': 'array',
          'minItems': 1,
          'maxItems': DocumentEditBounds.maxEdits,
          'items': <String, Object?>{
            'type': 'object',
            'additionalProperties': false,
            'required': <String>['range', 'replacement'],
            'properties': <String, Object?>{
              'range': <String, Object?>{
                'type': 'object',
                'additionalProperties': false,
                'required': <String>['start', 'end'],
                'properties': <String, Object?>{
                  'start': <String, Object?>{'type': 'integer', 'minimum': 0},
                  'end': <String, Object?>{'type': 'integer', 'minimum': 0},
                },
              },
              'replacement': <String, Object?>{
                'type': 'string',
                'maxLength': DocumentEditBounds.maxReplacementCodeUnits,
              },
            },
          },
        },
      },
    },
  };

  static const Map<String, Object?> _applyDocumentEditTool = <String, Object?>{
    'name': 'relgeo_apply_document_edit',
    'description':
        'Apply one bounded patch to the active RelGeo document. Use only when the user explicitly asks to create or change the drawing. Read the latest document ID and revision first. The change is one undoable editor transaction and is not saved automatically.',
    'inputSchema': <String, Object?>{
      'type': 'object',
      'additionalProperties': false,
      'required': <String>[
        'baseDocumentId',
        'baseRevision',
        'summary',
        'edits',
      ],
      'properties': <String, Object?>{
        'baseDocumentId': <String, Object?>{'type': 'string', 'minLength': 1},
        'baseRevision': <String, Object?>{'type': 'integer', 'minimum': 0},
        'summary': <String, Object?>{
          'type': 'string',
          'minLength': 1,
          'maxLength': DocumentEditBounds.maxSummaryCodeUnits,
        },
        'rationale': <String, Object?>{
          'type': 'string',
          'maxLength': DocumentEditBounds.maxRationaleCodeUnits,
        },
        'edits': <String, Object?>{
          'type': 'array',
          'minItems': 1,
          'maxItems': DocumentEditBounds.maxEdits,
          'items': <String, Object?>{
            'type': 'object',
            'additionalProperties': false,
            'required': <String>['range', 'replacement'],
            'properties': <String, Object?>{
              'range': <String, Object?>{
                'type': 'object',
                'additionalProperties': false,
                'required': <String>['start', 'end'],
                'properties': <String, Object?>{
                  'start': <String, Object?>{'type': 'integer', 'minimum': 0},
                  'end': <String, Object?>{'type': 'integer', 'minimum': 0},
                },
              },
              'replacement': <String, Object?>{
                'type': 'string',
                'maxLength': DocumentEditBounds.maxReplacementCodeUnits,
              },
            },
          },
        },
      },
    },
  };

  static const Map<String, Object?> _capabilities = <String, Object?>{
    'server': 'relgeo-mcp',
    'mode': 'read-only desktop preview',
    'tools': <Map<String, String>>[
      <String, String>{
        'name': 'relgeo_get_capabilities',
        'description': 'Report the tools, resources, and current limitations.',
      },
      <String, String>{
        'name': 'relgeo_find_syntax',
        'description': 'Find matching normative rules in the RelGeo spec.',
      },
      <String, String>{
        'name': 'relgeo_get_syntax_rule',
        'description': 'Read a normative rule from the RelGeo spec.',
      },
      <String, String>{
        'name': 'relgeo_get_examples',
        'description': 'Provide secondary, illustrative shape examples.',
      },
      <String, String>{
        'name': 'relgeo_get_active_document',
        'description':
            'Read the active source, identity, revision, and dirty state.',
      },
    ],
    'resources': <String>[
      'relgeo://document/active',
      'relgeo://document/active/diagnostics',
    ],
    'limitations': <String>[
      'Cannot create or edit drawings.',
      'Full-spec search requires a pinned local Markdown snapshot supplied by the host.',
      'Includes beginner examples for a square and rectangle as illustrations, not as normative rules.',
      'Does not provide standalone validation or rendering.',
      'Can read only the active desktop document and its diagnostics.',
    ],
  };

  static const Map<String, Object?> _capabilitiesTool = <String, Object?>{
    'name': 'relgeo_get_capabilities',
    'description':
        'Use this tool when asked what RelGeo MCP can do. It reports available tools, resources, and limitations for the current permission mode.',
    'inputSchema': <String, Object?>{
      'type': 'object',
      'additionalProperties': false,
      'properties': <String, Object?>{},
    },
  };

  static const Map<String, Object?> _findSyntaxTool = <String, Object?>{
    'name': 'relgeo_find_syntax',
    'description':
        'Search the pinned local RelGeo specification before giving syntax guidance. The result is unavailable until the host supplies the full snapshot.',
    'inputSchema': <String, Object?>{
      'type': 'object',
      'additionalProperties': false,
      'required': <String>['query'],
      'properties': <String, Object?>{
        'query': <String, Object?>{'type': 'string', 'minLength': 1},
        'specVersion': <String, Object?>{
          'type': 'string',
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
  };

  static const Map<String, Object?> _getSyntaxRuleTool = <String, Object?>{
    'name': 'relgeo_get_syntax_rule',
    'description':
        'Read a currently indexed versioned normative rule from the RelGeo specification. Prefer this rule over examples when explaining valid syntax.',
    'inputSchema': <String, Object?>{
      'type': 'object',
      'additionalProperties': false,
      'required': <String>['ruleId'],
      'properties': <String, Object?>{
        'ruleId': <String, Object?>{'type': 'string', 'minLength': 1},
        'specVersion': <String, Object?>{
          'type': 'string',
          'default': relGeoMvpSpecVersion,
        },
      },
    },
  };

  static const Map<String, Object?> _examplesTool = <String, Object?>{
    'name': 'relgeo_get_examples',
    'description':
        'Find a beginner-friendly, copyable RelGeo example for a natural-language shape request. Use this to answer how to draw basic shapes. It only provides guidance and does not change the active document.',
    'inputSchema': <String, Object?>{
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
          'default': relGeoMvpSpecVersion,
        },
        'maxResults': <String, Object?>{
          'type': 'integer',
          'minimum': 1,
          'maximum': 24,
          'default': 6,
        },
      },
    },
  };

  static final List<ExampleResult> _desktopExamples = <ExampleResult>[
    ExampleResult(
      exampleId: 'square-basic',
      title: 'Persegi sederhana',
      description:
          'Gunakan type: rect dengan lebar dan tinggi sama. Ukuran mengikuti unit scene (mm pada contoh ini).',
      source: '''version: 0.5
scene:
  unit: mm
  padding: 10
  autoSize: true

objects:
  persegi:
    type: rect
    size: [50, 50]
    place:
      topLeft: [0, 0]
''',
      provenance: const McpProvenance(
        source: McpProvenanceSource.example,
        sourceUrl:
            'https://github.com/relgeo/workspace/blob/main/playground/src/assets/examples/basics/01_fundamentals.yaml',
        specVersion: relGeoMvpSpecVersion,
        revision: 'v0.5',
      ),
    ),
    ExampleResult(
      exampleId: 'rectangle-basic',
      title: 'Persegi panjang sederhana',
      description:
          'Gunakan type: rect; pasangan size berisi lebar lalu tinggi dalam unit scene.',
      source: '''version: 0.5
scene:
  unit: mm
  padding: 10
  autoSize: true

objects:
  persegi_panjang:
    type: rect
    size: [80, 50]
    place:
      topLeft: [0, 0]
''',
      provenance: const McpProvenance(
        source: McpProvenanceSource.example,
        sourceUrl:
            'https://github.com/relgeo/workspace/blob/main/playground/src/assets/examples/basics/01_fundamentals.yaml',
        specVersion: relGeoMvpSpecVersion,
        revision: 'v0.5',
      ),
    ),
  ];

  static Map<String, Object?> _getDesktopExamples(Object? rawArguments) {
    if (rawArguments is! Map ||
        rawArguments.keys.any((key) => key is! String)) {
      throw const McpDispatchException(
        -32602,
        'relgeo_get_examples arguments must be an object',
      );
    }
    final arguments = Map<String, Object?>.from(
      rawArguments.cast<String, Object?>(),
    );
    const allowed = <String>{'query', 'exampleId', 'specVersion', 'maxResults'};
    final unknown = arguments.keys.where((key) => !allowed.contains(key));
    if (unknown.isNotEmpty) {
      throw McpDispatchException(
        -32602,
        'Unknown relgeo_get_examples argument: ${unknown.first}',
      );
    }
    final query = arguments['query'];
    final exampleId = arguments['exampleId'];
    if ((query != null && (query is! String || query.trim().isEmpty)) ||
        (exampleId != null &&
            (exampleId is! String || exampleId.trim().isEmpty)) ||
        (query == null && exampleId == null)) {
      throw const McpDispatchException(
        -32602,
        'relgeo_get_examples requires a non-empty query or exampleId',
      );
    }
    final specVersion = arguments['specVersion'];
    if (specVersion != null && specVersion != relGeoMvpSpecVersion) {
      throw McpDispatchException(
        -32602,
        'Desktop examples support RelGeo $relGeoMvpSpecVersion only',
      );
    }
    final rawMaxResults = arguments['maxResults'];
    if (rawMaxResults != null &&
        (rawMaxResults is! int || rawMaxResults < 1 || rawMaxResults > 24)) {
      throw const McpDispatchException(
        -32602,
        'maxResults must be an integer from 1 to 24',
      );
    }
    final normalizedQuery = query is String ? query.toLowerCase().trim() : null;
    final normalizedId = exampleId is String
        ? exampleId.toLowerCase().trim()
        : null;
    final matches = _desktopExamples
        .where((example) {
          if (normalizedId != null) return example.exampleId == normalizedId;
          final haystack =
              '${example.exampleId} ${example.title} ${example.description}'
                  .toLowerCase();
          final aliases = <String, List<String>>{
            'square-basic': <String>['square', 'persegi', 'kotak'],
            'rectangle-basic': <String>[
              'rectangle',
              'persegi panjang',
              'kotak',
              'rect',
            ],
          }[example.exampleId]!;
          return haystack.contains(normalizedQuery!) ||
              aliases.any(normalizedQuery.contains);
        })
        .take(rawMaxResults as int? ?? 6)
        .toList(growable: false);
    return ExamplesResult(examples: matches).toJson();
  }

  static Map<String, Object?> _findDesktopSyntax(Object? rawArguments) {
    final arguments = _desktopArguments(rawArguments, 'relgeo_find_syntax');
    _rejectDesktopArguments(arguments, const <String>{
      'query',
      'specVersion',
      'maxResults',
    }, 'relgeo_find_syntax');
    final query = arguments['query'];
    if (query is! String || query.trim().isEmpty) {
      throw const McpDispatchException(
        -32602,
        'relgeo_find_syntax requires a non-empty query',
      );
    }
    _requireDesktopSpecVersion(arguments['specVersion']);
    final maxResults = arguments['maxResults'] ?? 8;
    if (maxResults is! int || maxResults < 1 || maxResults > 32) {
      throw const McpDispatchException(
        -32602,
        'maxResults must be an integer from 1 to 32',
      );
    }
    // The legacy desktop-only route has no corpus owner. It must not invent a
    // rule from a hardcoded preview; hosts with a snapshot use SpecSectionIndex
    // through RelGeoMcpToolDispatcher instead.
    return FindSyntaxResult(
      query: query,
      matches: const <SyntaxMatch>[],
    ).toJson();
  }

  DocumentEditProposal _parseDesktopDocumentEdit(
    Object? rawArguments, {
    String toolName = 'relgeo_review_proposed_patch',
  }) {
    final arguments = _desktopArguments(rawArguments, toolName);
    _rejectDesktopArguments(arguments, const <String>{
      'baseDocumentId',
      'baseRevision',
      'summary',
      'rationale',
      'edits',
    }, toolName);
    final documentId = arguments['baseDocumentId'];
    if (documentId is! String || documentId.isEmpty) {
      throw const McpDispatchException(
        -32602,
        'baseDocumentId must be a non-empty string',
      );
    }
    final revision = arguments['baseRevision'];
    if (revision is! int || revision < 0) {
      throw const McpDispatchException(
        -32602,
        'baseRevision must be a non-negative integer',
      );
    }
    final summary = arguments['summary'];
    if (summary is! String || summary.isEmpty) {
      throw const McpDispatchException(
        -32602,
        'summary must be a non-empty string',
      );
    }
    final rationale = arguments['rationale'];
    if (rationale != null && rationale is! String) {
      throw const McpDispatchException(-32602, 'rationale must be a string');
    }
    final rawEdits = arguments['edits'];
    if (rawEdits is! List ||
        rawEdits.isEmpty ||
        rawEdits.length > DocumentEditBounds.maxEdits) {
      throw const McpDispatchException(
        -32602,
        'edits must contain between 1 and 64 patches',
      );
    }
    final edits = <DocumentEdit>[];
    for (final rawEdit in rawEdits) {
      if (rawEdit is! Map || rawEdit.keys.any((key) => key is! String)) {
        throw const McpDispatchException(-32602, 'each edit must be an object');
      }
      final edit = Map<String, Object?>.from(rawEdit.cast<String, Object?>());
      _rejectDesktopArguments(edit, const <String>{
        'range',
        'replacement',
      }, 'edit');
      final rawRange = edit['range'];
      if (rawRange is! Map || rawRange.keys.any((key) => key is! String)) {
        throw const McpDispatchException(
          -32602,
          'edit.range must be an object',
        );
      }
      final range = Map<String, Object?>.from(rawRange.cast<String, Object?>());
      _rejectDesktopArguments(range, const <String>{'start', 'end'}, 'range');
      final start = range['start'];
      final end = range['end'];
      final replacement = edit['replacement'];
      if (start is! int || start < 0 || end is! int || end < start) {
        throw const McpDispatchException(-32602, 'edit range is invalid');
      }
      if (replacement is! String) {
        throw const McpDispatchException(
          -32602,
          'edit.replacement must be a string',
        );
      }
      edits.add(
        DocumentEdit(
          range: SourceRange(start: start, end: end),
          replacement: replacement,
        ),
      );
    }
    return DocumentEditProposal(
      baseDocumentId: documentId,
      baseRevision: revision,
      summary: summary,
      rationale: rationale as String?,
      edits: edits,
    );
  }

  Future<Map<String, Object?>> _reviewDesktopDocumentEdit(
    Object? rawArguments,
  ) async {
    final proposal = _parseDesktopDocumentEdit(rawArguments);
    final result = await activeBridge!.reviewDocumentEdit(proposal);
    return result.toJson();
  }

  Future<Map<String, Object?>> _applyDesktopDocumentEdit(
    Object? rawArguments, {
    McpCancellationToken? cancellation,
  }) async {
    final proposal = _parseDesktopDocumentEdit(
      rawArguments,
      toolName: 'relgeo_apply_document_edit',
    );
    final token = cancellation ?? McpCancellationToken();
    token.throwIfCancelled();
    final result = await activeBridge!.applyDocumentEditGuarded(
      proposal,
      token,
    );
    return result.toJson();
  }

  static Map<String, Object?> _getDesktopSyntaxRule(Object? rawArguments) {
    final arguments = _desktopArguments(rawArguments, 'relgeo_get_syntax_rule');
    _rejectDesktopArguments(arguments, const <String>{
      'ruleId',
      'specVersion',
    }, 'relgeo_get_syntax_rule');
    final ruleId = arguments['ruleId'];
    if (ruleId is! String || ruleId.trim().isEmpty) {
      throw const McpDispatchException(
        -32602,
        'relgeo_get_syntax_rule requires a non-empty ruleId',
      );
    }
    _requireDesktopSpecVersion(arguments['specVersion']);
    throw McpDispatchException(
      -32601,
      'No desktop syntax rule is available until the full spec snapshot is loaded',
      data: <String, Object?>{'ruleId': ruleId},
    );
  }

  static Map<String, Object?> _desktopArguments(
    Object? rawArguments,
    String toolName,
  ) {
    if (rawArguments is! Map ||
        rawArguments.keys.any((key) => key is! String)) {
      throw McpDispatchException(
        -32602,
        '$toolName arguments must be an object',
      );
    }
    return Map<String, Object?>.from(rawArguments.cast<String, Object?>());
  }

  static void _rejectDesktopArguments(
    Map<String, Object?> arguments,
    Set<String> allowed,
    String toolName,
  ) {
    final unknown = arguments.keys.where((key) => !allowed.contains(key));
    if (unknown.isNotEmpty) {
      throw McpDispatchException(
        -32602,
        'Unknown $toolName argument: ${unknown.first}',
      );
    }
  }

  static void _requireDesktopSpecVersion(Object? specVersion) {
    if (specVersion != null && specVersion != relGeoMvpSpecVersion) {
      throw McpDispatchException(
        -32602,
        'Desktop syntax guidance supports RelGeo $relGeoMvpSpecVersion only',
        category: McpErrorCategory.unsupportedSpecVersion,
        data: <String, Object?>{
          'diagnosticCode': relGeoUnsupportedSpecVersionCode,
          'requestedSpecVersion': specVersion,
          'availableSpecVersion': relGeoMvpSpecVersion,
        },
      );
    }
  }

  static void _requireNoArguments(Object? value, String toolName) {
    if (value != null && (value is! Map || value.isNotEmpty)) {
      throw McpDispatchException(-32602, '$toolName accepts no arguments');
    }
  }

  static Map<String, Object?> _params(Map<String, Object?> message) {
    final raw = message['params'];
    if (raw == null) return <String, Object?>{};
    if (raw is! Map || raw.keys.any((key) => key is! String)) {
      throw const McpDispatchException(-32602, 'params must be an object');
    }
    return <String, Object?>{
      for (final entry in raw.entries) entry.key as String: entry.value,
    };
  }

  static Map<String, Object?> _requiredParams(
    Map<String, Object?> message,
    bool hasId,
    Object? id,
  ) {
    final raw = message['params'];
    if (raw is! Map || raw.keys.any((key) => key is! String)) {
      throw const McpDispatchException(-32602, 'params must be an object');
    }
    return <String, Object?>{
      for (final entry in raw.entries) entry.key as String: entry.value,
    };
  }

  static Map<String, Object?>? _response(
    bool hasId,
    Object? id, {
    Map<String, Object?>? result,
    McpDispatchException? error,
  }) {
    if (!hasId) return null;
    return <String, Object?>{
      'jsonrpc': '2.0',
      'id': id,
      if (result != null) 'result': result,
      if (error != null) 'error': error.toJson(),
    };
  }
}
