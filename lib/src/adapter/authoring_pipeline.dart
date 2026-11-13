import 'dart:async';

import '../contract/mcp_schema.dart';
import '../contract/session_bridge.dart';

/// Semantic validation owner that receives the same context as downstream
/// language-service/core/renderer owners.
typedef ContextualValidationHandler =
    FutureOr<ValidationResult> Function(
      ValidateSourceInput input,
      McpSharedAuthoringContext context,
    );

typedef ContextualExampleHandler =
    FutureOr<ExamplesResult> Function(
      GetExamplesInput input,
      McpSharedAuthoringContext context,
    );

typedef ContextualCompletionHandler =
    FutureOr<CompletionResult> Function(
      CompleteSourceInput input,
      McpSharedAuthoringContext context,
    );

typedef ContextualProducerValidationHandler =
    FutureOr<McpProducerValidationResult> Function(
      ValidateSourceInput input,
      McpSharedAuthoringContext context,
    );

typedef ContextualProducerCompletionHandler =
    FutureOr<McpProducerCompletionResult> Function(
      CompleteSourceInput input,
      McpSharedAuthoringContext context,
    );

typedef ContextualExplanationHandler =
    FutureOr<DiagnosticExplanationResult> Function(
      ExplainDiagnosticInput input,
      McpSharedAuthoringContext context,
    );

/// Renderer owner used by the contextual authoring pipeline.
typedef ContextualRenderHandler =
    FutureOr<RenderResult> Function(
      RenderSourceInput input,
      McpSharedAuthoringContext context,
    );

/// Converts a producer exception into the lossless MCP domain-error envelope.
typedef McpDomainErrorMapper =
    McpDomainError Function(Object error, McpSharedAuthoringContext context);

/// Exception raised after a producer failure has been mapped at the MCP
/// boundary. The original exception is intentionally not serialized.
class McpAuthoringFailure implements Exception {
  const McpAuthoringFailure(this.error);

  final McpDomainError error;

  Map<String, Object?> toJson() => <String, Object?>{
    'category': 'domain-error',
    'error': error.toJson(),
  };

  @override
  String toString() => 'McpAuthoringFailure(${error.code}): ${error.message}';
}

/// Composes the semantic authoring boundary without making the MCP package a
/// second parser or resolver. Every owner sees one identity/source context;
/// producer failures cross the boundary as structured domain errors.
class McpAuthoringPipeline {
  const McpAuthoringPipeline({
    required this.validateSource,
    required this.renderSource,
    required this.mapDomainError,
    this.getExamples,
    this.completeSource,
    this.explainDiagnostic,
  });

  final ContextualValidationHandler validateSource;
  final ContextualRenderHandler renderSource;
  final McpDomainErrorMapper mapDomainError;
  final ContextualExampleHandler? getExamples;
  final ContextualCompletionHandler? completeSource;
  final ContextualExplanationHandler? explainDiagnostic;

  /// Builds the MCP boundary from explicit core/language-service producer
  /// results. The conversion is intentionally centralized so producer fields
  /// and provenance cannot be dropped by individual call sites.
  factory McpAuthoringPipeline.fromProducers({
    required ContextualProducerValidationHandler producerValidateSource,
    required ContextualProducerCompletionHandler producerCompleteSource,
    required ContextualRenderHandler renderSource,
    required McpDomainErrorMapper mapDomainError,
    ContextualExampleHandler? getExamples,
    ContextualExplanationHandler? explainDiagnostic,
  }) => McpAuthoringPipeline(
    validateSource: (input, context) async =>
        (await producerValidateSource(input, context)).toMcpResult(),
    completeSource: (input, context) async =>
        (await producerCompleteSource(input, context)).toMcpResult(),
    renderSource: renderSource,
    mapDomainError: mapDomainError,
    getExamples: getExamples,
    explainDiagnostic: explainDiagnostic,
  );

  Future<ExamplesResult> examples(
    GetExamplesInput input,
    McpSharedAuthoringContext context,
  ) async {
    final handler = getExamples;
    if (handler == null) {
      throw StateError('No examples owner is configured');
    }
    _validateVersion(input.specVersion, context);
    try {
      final result = await handler(input, context);
      for (final example in result.examples) {
        _validateProvenance(example.provenance, input.specVersion);
        if (example.validationProvenance != null) {
          _validateProvenance(example.validationProvenance!, input.specVersion);
        }
        if (example.semanticallyValid == false) {
          throw const FormatException(
            'example owner returned a semantically invalid example',
          );
        }
      }
      return result;
    } catch (error) {
      throw McpAuthoringFailure(mapDomainError(error, context));
    }
  }

  Future<CompletionResult> complete(
    CompleteSourceInput input,
    McpSharedAuthoringContext context,
  ) async {
    final handler = completeSource;
    if (handler == null) {
      throw StateError('No completion owner is configured');
    }
    _validateVersion(input.specVersion, context);
    _validateIdentity(input.identity, context);
    try {
      final result = await handler(input, context);
      if (result.identity != null) {
        _validateIdentity(result.identity, context);
      }
      for (final proposal in result.items) {
        for (final provenance in proposal.basedOn) {
          _validateProvenance(provenance, input.specVersion);
        }
      }
      return result.withIdentityIfMissing(input.identity ?? context.identity);
    } catch (error) {
      throw McpAuthoringFailure(mapDomainError(error, context));
    }
  }

  Future<DiagnosticExplanationResult> explain(
    ExplainDiagnosticInput input,
    McpSharedAuthoringContext context,
  ) async {
    final handler = explainDiagnostic;
    if (handler == null) {
      throw StateError('No diagnostic explanation owner is configured');
    }
    _validateVersion(input.specVersion, context);
    try {
      final result = await handler(input, context);
      if (result.code != null && result.code != input.code) {
        throw const FormatException(
          'diagnostic explanation returned a different code',
        );
      }
      _validateDocumentationProvenance(
        result.documentation.provenance,
        input.specVersion,
      );
      return result;
    } catch (error) {
      throw McpAuthoringFailure(mapDomainError(error, context));
    }
  }

  Future<ValidationResult> validate(
    ValidateSourceInput input,
    McpSharedAuthoringContext context,
  ) async {
    _validateContext(input, context);
    try {
      final result = await validateSource(input, context);
      if (result.source != input.source ||
          result.sourceKind != input.sourceKind ||
          result.specVersion != input.specVersion) {
        throw const FormatException(
          'semantic validation changed source identity or specVersion',
        );
      }
      if (result.identity != null) {
        _validateIdentity(result.identity, context);
      }
      _validateProvenance(result.provenance, input.specVersion);
      _validateDiagnostics(result.diagnostics, input.specVersion);
      return _stableValidationResult(
        result.withIdentityIfMissing(context.identity),
      );
    } catch (error) {
      throw McpAuthoringFailure(mapDomainError(error, context));
    }
  }

  Future<RenderResult> render(
    RenderSourceInput input,
    McpSharedAuthoringContext context,
  ) async {
    try {
      _validateRenderContext(input, context);
      final result = await renderSource(input, context);
      if (result.format != input.format) {
        throw const FormatException('render result has a different format');
      }
      if (result.identity != null) {
        _validateIdentity(result.identity, context);
      }
      _validateProvenance(result.provenance, input.specVersion);
      if (result.content.trim().isEmpty) {
        throw const FormatException('render result content is empty');
      }
      if (result.content.length > McpReadOnlyBounds.maxRenderedCodeUnits) {
        throw const FormatException('render result content is oversized');
      }
      if (input.sheetId != null &&
          result.sheetId != null &&
          result.sheetId != input.sheetId) {
        throw const FormatException(
          'render result has a different sheet target',
        );
      }
      if (input.viewId != null &&
          result.viewId != null &&
          result.viewId != input.viewId) {
        throw const FormatException(
          'render result has a different view target',
        );
      }
      return result
          .withSheetIdIfMissing(input.sheetId)
          .withViewIdIfMissing(input.viewId)
          .withIdentityIfMissing(input.identity ?? context.identity);
    } catch (error) {
      throw McpAuthoringFailure(mapDomainError(error, context));
    }
  }

  static void _validateContext(
    ValidateSourceInput input,
    McpSharedAuthoringContext context,
  ) {
    if (context.sourceKind != input.sourceKind ||
        context.identity.specVersion != input.specVersion) {
      throw const FormatException(
        'shared authoring context does not match validation input',
      );
    }
  }

  static void _validateRenderContext(
    RenderSourceInput input,
    McpSharedAuthoringContext context,
  ) {
    if (context.identity.specVersion != input.specVersion ||
        context.sourceKind != input.sourceKind ||
        (input.identity != null &&
            !_sameIdentity(context.identity, input.identity!))) {
      throw const FormatException(
        'shared authoring context does not match render input',
      );
    }
  }

  static void _validateVersion(
    String specVersion,
    McpSharedAuthoringContext context,
  ) {
    if (context.identity.specVersion != specVersion) {
      throw const FormatException(
        'shared authoring context does not match requested specVersion',
      );
    }
  }

  static void _validateIdentity(
    McpLanguageServiceIdentity? value,
    McpSharedAuthoringContext context,
  ) {
    if (value != null && !_sameIdentity(value, context.identity)) {
      throw const FormatException(
        'owner result identity does not match shared authoring context',
      );
    }
  }

  static bool _sameIdentity(
    McpLanguageServiceIdentity left,
    McpLanguageServiceIdentity right,
  ) =>
      left.documentId == right.documentId &&
      left.version == right.version &&
      left.requestId == right.requestId &&
      left.specVersion == right.specVersion &&
      left.sourceRevision == right.sourceRevision &&
      left.protocolVersion == right.protocolVersion &&
      left.positionEncoding == right.positionEncoding;

  static void _validateProvenance(McpProvenance value, String specVersion) {
    if (value.specVersion != specVersion || value.revision.isEmpty) {
      throw const FormatException(
        'owner provenance does not match the requested spec revision',
      );
    }
  }

  static void _validateDiagnostics(
    List<RelGeoDiagnostic> diagnostics,
    String specVersion,
  ) {
    if (diagnostics.length > McpReadOnlyBounds.maxDiagnosticCount) {
      throw const FormatException(
        'semantic validation returned too many diagnostics',
      );
    }
    for (final diagnostic in diagnostics) {
      if (diagnostic.message.length > McpReadOnlyBounds.maxSourceCodeUnits) {
        throw const FormatException(
          'semantic validation returned an oversized diagnostic message',
        );
      }
      final provenance = diagnostic.provenance;
      if (provenance != null) {
        _validateProvenance(provenance, specVersion);
      }
    }
  }

  static void _validateDocumentationProvenance(
    DocumentationProvenance value,
    String specVersion,
  ) {
    if (value.specVersion != specVersion || value.revision.isEmpty) {
      throw const FormatException(
        'diagnostic explanation provenance does not match the requested spec revision',
      );
    }
  }

  static ValidationResult _stableValidationResult(ValidationResult result) {
    final diagnostics = List<RelGeoDiagnostic>.of(result.diagnostics);
    diagnostics.sort((left, right) {
      final path = (left.path ?? '').compareTo(right.path ?? '');
      if (path != 0) return path;
      final code = left.code.compareTo(right.code);
      if (code != 0) return code;
      final range = (left.range?.start.line ?? -1).compareTo(
        right.range?.start.line ?? -1,
      );
      if (range != 0) return range;
      final character = (left.range?.start.character ?? -1).compareTo(
        right.range?.start.character ?? -1,
      );
      if (character != 0) return character;
      final endLine = (left.range?.end.line ?? -1).compareTo(
        right.range?.end.line ?? -1,
      );
      if (endLine != 0) return endLine;
      final endCharacter = (left.range?.end.character ?? -1).compareTo(
        right.range?.end.character ?? -1,
      );
      if (endCharacter != 0) return endCharacter;
      final severity = left.severity.name.compareTo(right.severity.name);
      if (severity != 0) return severity;
      final origin = left.origin.wireValue.compareTo(right.origin.wireValue);
      if (origin != 0) return origin;
      return left.message.compareTo(right.message);
    });
    return ValidationResult(
      source: result.source,
      sourceKind: result.sourceKind,
      valid: result.valid,
      specVersion: result.specVersion,
      diagnostics: List<RelGeoDiagnostic>.unmodifiable(diagnostics),
      provenance: result.provenance,
      identity: result.identity,
      readiness: result.readiness,
      recoveryState: result.recoveryState,
    );
  }
}
