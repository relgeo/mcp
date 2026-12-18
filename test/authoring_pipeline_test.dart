import 'package:relgeo_mcp/relgeo_mcp.dart';
import 'package:test/test.dart';

void main() {
  const provenance = McpProvenance(
    source: McpProvenanceSource.core,
    sourceUrl: 'https://github.com/relgeo/core',
    specVersion: '0.5',
    revision: 'core-fixture',
  );
  const identity = McpLanguageServiceIdentity(
    documentId: 'doc-1',
    version: 4,
    requestId: 'req-4',
    specVersion: '0.5',
    sourceRevision: 'rev-4',
  );
  const context = McpSharedAuthoringContext(
    identity: identity,
    sourceKind: SourceArtifactKind.proposal,
  );

  test('semantic validation preserves shared context and identity', () async {
    final pipeline = McpAuthoringPipeline(
      validateSource: (input, receivedContext) {
        expect(receivedContext.matches(context), isTrue);
        return ValidationResult(
          source: input.source,
          sourceKind: input.sourceKind,
          valid: true,
          specVersion: input.specVersion,
          diagnostics: const <RelGeoDiagnostic>[],
          provenance: provenance,
        );
      },
      renderSource: (_, __) => throw StateError('not used'),
      mapDomainError: (_, __) => throw StateError('not used'),
    );

    final result = await pipeline.validate(
      const ValidateSourceInput(
        source: 'objects: {}',
        sourceKind: SourceArtifactKind.proposal,
        validationTarget: McpValidationTarget.semantic,
        identity: identity,
      ),
      context,
    );

    expect(result.valid, isTrue);
    expect(result.identity, identity);
    expect(result.toJson()['readiness'], isNull);
  });

  test(
    'producer validation maps diagnostic fields and provenance losslessly',
    () async {
      final pipeline = McpAuthoringPipeline.fromProducers(
        producerValidateSource: (input, _) => McpProducerValidationResult(
          source: input.source,
          sourceKind: input.sourceKind,
          valid: false,
          specVersion: input.specVersion,
          provenance: provenance,
          diagnostics: const <McpProducerDiagnostic>[
            McpProducerDiagnostic(
              code: 'UNKNOWN_REFERENCE',
              message: 'missing reference',
              severity: DiagnosticSeverity.error,
              origin: McpProvenanceSource.core,
              phase: 'resolve',
              path: 'objects.edge.from',
              provenance: provenance,
            ),
          ],
        ),
        producerCompleteSource: (_, __) => const McpProducerCompletionResult(
          items: <McpProducerCompletionProposal>[],
        ),
        renderSource: (_, __) => throw StateError('not used'),
        mapDomainError: (_, __) => throw StateError('not used'),
      );

      final result = await pipeline.validate(
        const ValidateSourceInput(
          source: 'objects: {}',
          sourceKind: SourceArtifactKind.proposal,
          identity: identity,
        ),
        context,
      );

      expect(result.diagnostics.single.code, 'UNKNOWN_REFERENCE');
      expect(result.diagnostics.single.origin, McpProvenanceSource.core);
      expect(result.diagnostics.single.phase, 'resolve');
      expect(result.diagnostics.single.path, 'objects.edge.from');
      expect(result.diagnostics.single.provenance, provenance);
    },
  );

  test(
    'Boolean result diagnostics retain code path phase and spec version through MCP',
    () async {
      const source = '''
version: 0.5
objects:
  base:
    type: rect
    size: [10, 10]
  result:
    type: boolean
    operation: subtract
    base: base
    tools: [missing]
    result:
      mode: single
      pick: -1
''';
      final pipeline = McpAuthoringPipeline.fromProducers(
        producerValidateSource: (input, _) => McpProducerValidationResult(
          source: input.source,
          sourceKind: input.sourceKind,
          valid: false,
          specVersion: input.specVersion,
          provenance: provenance,
          diagnostics: const <McpProducerDiagnostic>[
            McpProducerDiagnostic(
              code: 'UNKNOWN_REFERENCE',
              message: 'Unknown Boolean tool reference.',
              severity: DiagnosticSeverity.error,
              origin: McpProvenanceSource.core,
              phase: 'resolve',
              path: 'objects.result.tools[0]',
              provenance: provenance,
            ),
          ],
        ),
        producerCompleteSource: (_, __) => const McpProducerCompletionResult(
          items: <McpProducerCompletionProposal>[],
        ),
        renderSource: (_, __) => throw StateError('not used'),
        mapDomainError: (_, __) => throw StateError('not used'),
      );

      final result = await pipeline.validate(
        const ValidateSourceInput(
          source: source,
          sourceKind: SourceArtifactKind.proposal,
          identity: identity,
        ),
        context,
      );

      expect(result.source, source);
      expect(result.specVersion, '0.5');
      expect(result.valid, isFalse);
      expect(result.diagnostics, hasLength(1));
      expect(result.diagnostics.single.code, 'UNKNOWN_REFERENCE');
      expect(result.diagnostics.single.phase, 'resolve');
      expect(result.diagnostics.single.path, 'objects.result.tools[0]');
      expect(result.diagnostics.single.provenance, provenance);
    },
  );

  test('producer completion mapping populates proposal provenance', () async {
    final pipeline = McpAuthoringPipeline.fromProducers(
      producerValidateSource: (_, __) => McpProducerValidationResult(
        source: 'objects: {}',
        sourceKind: SourceArtifactKind.proposal,
        valid: true,
        specVersion: '0.5',
        provenance: provenance,
        diagnostics: const <McpProducerDiagnostic>[],
      ),
      producerCompleteSource: (_, __) => McpProducerCompletionResult(
        items: const <McpProducerCompletionProposal>[
          McpProducerCompletionProposal(
            label: 'objects',
            insertText: 'objects:',
            kind: 'keyword',
            basedOn: <McpProvenance>[provenance],
          ),
        ],
      ),
      renderSource: (_, __) => throw StateError('not used'),
      mapDomainError: (_, __) => throw StateError('not used'),
    );

    final result = await pipeline.complete(
      const CompleteSourceInput(
        source: 'objects: {}',
        position: TextPosition(line: 0, character: 8),
        identity: identity,
      ),
      context,
    );

    expect(result.items.single.basedOn, <McpProvenance>[provenance]);
    expect(result.items.single.basedOn.single.source, McpProvenanceSource.core);
    expect(result.items.single.basedOn.single.revision, 'core-fixture');
  });

  test(
    'semantic validation rejects an owner identity from another document',
    () async {
      final pipeline = McpAuthoringPipeline(
        validateSource: (_, __) => ValidationResult(
          source: 'objects: {}',
          sourceKind: SourceArtifactKind.proposal,
          valid: true,
          specVersion: '0.5',
          diagnostics: const <RelGeoDiagnostic>[],
          provenance: provenance,
          identity: const McpLanguageServiceIdentity(
            documentId: 'other-document',
            version: 4,
            requestId: 'req-4',
            specVersion: '0.5',
            sourceRevision: 'rev-4',
          ),
        ),
        renderSource: (_, __) => throw StateError('not used'),
        mapDomainError: (_, __) => McpDomainError(
          code: 'IDENTITY_MISMATCH',
          message: 'owner returned another document identity',
          severity: DiagnosticSeverity.error,
          origin: McpProvenanceSource.languageService,
          provenance: provenance,
        ),
      );

      await expectLater(
        pipeline.validate(
          const ValidateSourceInput(
            source: 'objects: {}',
            sourceKind: SourceArtifactKind.proposal,
            identity: identity,
          ),
          context,
        ),
        throwsA(
          isA<McpAuthoringFailure>().having(
            (failure) => failure.error.code,
            'code',
            'IDENTITY_MISMATCH',
          ),
        ),
      );
    },
  );

  test(
    'semantic validation rejects diagnostics from another spec revision',
    () async {
      final pipeline = McpAuthoringPipeline(
        validateSource: (_, __) => ValidationResult(
          source: 'objects: {}',
          sourceKind: SourceArtifactKind.proposal,
          valid: false,
          specVersion: '0.5',
          diagnostics: const <RelGeoDiagnostic>[
            RelGeoDiagnostic(
              code: 'STALE_DIAGNOSTIC',
              message: 'stale',
              severity: DiagnosticSeverity.error,
              origin: McpProvenanceSource.core,
              provenance: McpProvenance(
                source: McpProvenanceSource.core,
                sourceUrl: 'https://github.com/relgeo/core',
                specVersion: '0.4',
                revision: 'old-revision',
              ),
            ),
          ],
          provenance: provenance,
        ),
        renderSource: (_, __) => throw StateError('not used'),
        mapDomainError: (_, __) => McpDomainError(
          code: 'PROVENANCE_MISMATCH',
          message: 'diagnostic revision does not match the request',
          severity: DiagnosticSeverity.error,
          origin: McpProvenanceSource.core,
          provenance: provenance,
        ),
      );

      await expectLater(
        pipeline.validate(
          const ValidateSourceInput(
            source: 'objects: {}',
            sourceKind: SourceArtifactKind.proposal,
            identity: identity,
          ),
          context,
        ),
        throwsA(
          isA<McpAuthoringFailure>().having(
            (failure) => failure.error.code,
            'code',
            'PROVENANCE_MISMATCH',
          ),
        ),
      );
    },
  );

  test('producer failures become lossless structured domain errors', () async {
    final pipeline = McpAuthoringPipeline(
      validateSource: (_, __) => throw StateError('unknown object'),
      renderSource: (_, __) => throw StateError('not used'),
      mapDomainError: (error, receivedContext) => McpDomainError(
        code: 'UNKNOWN_REFERENCE',
        message: error.toString(),
        severity: DiagnosticSeverity.error,
        origin: McpProvenanceSource.core,
        phase: 'resolve',
        path: 'objects.missing',
        provenance: provenance,
      ),
    );

    await expectLater(
      pipeline.validate(
        const ValidateSourceInput(
          source: 'objects: {}',
          sourceKind: SourceArtifactKind.proposal,
          validationTarget: McpValidationTarget.resolveReady,
          identity: identity,
        ),
        context,
      ),
      throwsA(
        isA<McpAuthoringFailure>().having(
          (failure) => failure.error.toJson(),
          'structured error',
          allOf(
            containsPair('code', 'UNKNOWN_REFERENCE'),
            containsPair('origin', 'core'),
            containsPair('phase', 'resolve'),
            containsPair('path', 'objects.missing'),
          ),
        ),
      ),
    );
  });

  test(
    'render boundary rejects a mismatched context before owner call',
    () async {
      var invoked = false;
      final pipeline = McpAuthoringPipeline(
        validateSource: (_, __) => throw StateError('not used'),
        renderSource: (_, __) {
          invoked = true;
          throw StateError('not used');
        },
        mapDomainError: (_, __) => McpDomainError(
          code: 'RENDER_CONTEXT_MISMATCH',
          message: 'render context does not match the request',
          severity: DiagnosticSeverity.error,
          origin: McpProvenanceSource.renderer,
          phase: 'render',
          provenance: provenance,
        ),
      );

      await expectLater(
        pipeline.render(
          const RenderSourceInput(
            source: 'objects: {}',
            sourceKind: SourceArtifactKind.proposal,
            specVersion: '0.4',
          ),
          context,
        ),
        throwsA(
          isA<McpAuthoringFailure>().having(
            (failure) => failure.error.toJson(),
            'structured render context error',
            allOf(
              containsPair('code', 'RENDER_CONTEXT_MISMATCH'),
              containsPair('phase', 'render'),
              containsPair('origin', 'renderer'),
            ),
          ),
        ),
      );
      expect(invoked, isFalse);
    },
  );

  test(
    'composes example validity, completion provenance, and explanations',
    () async {
      final pipeline = McpAuthoringPipeline(
        validateSource: (_, __) => throw StateError('not used'),
        renderSource: (_, __) => throw StateError('not used'),
        getExamples: (input, receivedContext) {
          expect(receivedContext.matches(context), isTrue);
          return ExamplesResult(
            examples: <ExampleResult>[
              ExampleResult(
                exampleId: 'square',
                title: 'Square',
                source: 'objects: {}',
                semanticallyValid: true,
                validationProvenance: provenance,
                provenance: const McpProvenance(
                  source: McpProvenanceSource.example,
                  sourceUrl: 'https://example.test/square',
                  specVersion: '0.5',
                  revision: 'example-revision',
                ),
              ),
            ],
          );
        },
        completeSource: (input, _) => CompletionResult(
          items: <CompletionProposal>[
            CompletionProposal(
              label: 'objects',
              insertText: 'objects:',
              kind: 'keyword',
              basedOn: const <McpProvenance>[
                McpProvenance(
                  source: McpProvenanceSource.spec,
                  sourceUrl: 'https://github.com/relgeo/spec',
                  specVersion: '0.5',
                  revision: 'core-fixture',
                ),
              ],
            ),
          ],
          identity: input.identity,
        ),
        explainDiagnostic: (input, _) => DiagnosticExplanationResult(
          code: input.code,
          documentation: DocumentationResult(
            title: input.code,
            content: 'Use a declared object type.',
            provenance: DocumentationProvenance(
              source: DocumentationSource.spec,
              sourceUrl: provenance.sourceUrl,
              specVersion: provenance.specVersion,
              revision: provenance.revision,
            ),
          ),
        ),
        mapDomainError: (_, __) => McpDomainError(
          code: 'OWNER_FAILURE',
          message: 'owner failed',
          severity: DiagnosticSeverity.error,
          origin: McpProvenanceSource.core,
          provenance: provenance,
        ),
      );

      final examples = await pipeline.examples(
        const GetExamplesInput(exampleId: 'square'),
        context,
      );
      final completion = await pipeline.complete(
        const CompleteSourceInput(
          source: 'objects: {}',
          position: TextPosition(line: 0, character: 8),
          identity: identity,
        ),
        context,
      );
      final explanation = await pipeline.explain(
        const ExplainDiagnosticInput(code: 'RG001'),
        context,
      );

      expect(examples.examples.single.semanticallyValid, isTrue);
      expect(completion.items.single.basedOn.single.isNormative, isTrue);
      expect(completion.identity, identity);
      expect(explanation.code, 'RG001');
    },
  );

  test(
    'completion echoes shared identity when the legacy input omits it',
    () async {
      final pipeline = McpAuthoringPipeline(
        validateSource: (_, __) => throw StateError('not used'),
        renderSource: (_, __) => throw StateError('not used'),
        completeSource: (_, __) =>
            const CompletionResult(items: <CompletionProposal>[]),
        mapDomainError: (_, __) => McpDomainError(
          code: 'OWNER_FAILURE',
          message: 'owner failed',
          severity: DiagnosticSeverity.error,
          origin: McpProvenanceSource.languageService,
          provenance: provenance,
        ),
      );

      final result = await pipeline.complete(
        const CompleteSourceInput(
          source: 'objects: {}',
          position: TextPosition(line: 0, character: 8),
        ),
        context,
      );

      expect(result.identity, identity);
    },
  );

  test('validation diagnostics are returned in a stable order', () async {
    final pipeline = McpAuthoringPipeline(
      validateSource: (_, __) => ValidationResult(
        source: 'objects: {}',
        sourceKind: SourceArtifactKind.proposal,
        valid: false,
        specVersion: '0.5',
        diagnostics: <RelGeoDiagnostic>[
          RelGeoDiagnostic(
            code: 'Z_CODE',
            message: 'z',
            severity: DiagnosticSeverity.error,
            origin: McpProvenanceSource.core,
            path: 'objects.z',
            provenance: provenance,
          ),
          RelGeoDiagnostic(
            code: 'A_CODE',
            message: 'a',
            severity: DiagnosticSeverity.error,
            origin: McpProvenanceSource.core,
            path: 'objects.a',
            provenance: provenance,
          ),
        ],
        provenance: provenance,
      ),
      renderSource: (_, __) => throw StateError('not used'),
      mapDomainError: (_, __) => throw StateError('not used'),
    );

    final result = await pipeline.validate(
      const ValidateSourceInput(
        source: 'objects: {}',
        sourceKind: SourceArtifactKind.proposal,
        identity: identity,
      ),
      context,
    );

    expect(result.diagnostics.map((item) => item.code), <String>[
      'A_CODE',
      'Z_CODE',
    ]);
  });

  test('render target mismatch is rejected before serialization', () async {
    final pipeline = McpAuthoringPipeline(
      validateSource: (_, __) => throw StateError('not used'),
      renderSource: (_, __) => const RenderResult(
        format: RenderFormat.svg,
        content: '<svg />',
        sheetId: 'sheet-a',
        viewId: 'view-b',
        provenance: provenance,
      ),
      mapDomainError: (_, __) => McpDomainError(
        code: 'RENDER_FAILURE',
        message: 'render failed',
        severity: DiagnosticSeverity.error,
        origin: McpProvenanceSource.renderer,
        provenance: provenance,
      ),
    );

    await expectLater(
      pipeline.render(
        const RenderSourceInput(
          source: 'objects: {}',
          sourceKind: SourceArtifactKind.proposal,
          sheetId: 'sheet-a',
          viewId: 'view-a',
        ),
        context,
      ),
      throwsA(isA<McpAuthoringFailure>()),
    );
  });

  test('render echoes target, context identity, and provenance', () async {
    final pipeline = McpAuthoringPipeline(
      validateSource: (_, __) => throw StateError('not used'),
      renderSource: (_, __) => const RenderResult(
        format: RenderFormat.svg,
        content: '<svg />',
        provenance: provenance,
      ),
      mapDomainError: (_, __) => throw StateError('not used'),
    );

    final result = await pipeline.render(
      const RenderSourceInput(
        source: 'objects: {}',
        sourceKind: SourceArtifactKind.proposal,
        sheetId: 'sheet-a',
        viewId: 'view-a',
        identity: identity,
      ),
      context,
    );

    expect(result.sheetId, 'sheet-a');
    expect(result.viewId, 'view-a');
    expect(result.identity, identity);
    expect(result.provenance.revision, 'core-fixture');
    expect(result.toJson(), containsPair('sheetId', 'sheet-a'));
    expect(result.toJson(), containsPair('viewId', 'view-a'));
    expect(result.toJson(), containsPair('identity', identity.toJson()));
  });

  test(
    'render rejects empty or untraceable owner output as structured failure',
    () async {
      const invalidProvenance = McpProvenance(
        source: McpProvenanceSource.renderer,
        sourceUrl: 'https://renderer.test',
        specVersion: '0.5',
        revision: '',
      );
      final pipeline = McpAuthoringPipeline(
        validateSource: (_, __) => throw StateError('not used'),
        renderSource: (_, __) => const RenderResult(
          format: RenderFormat.svg,
          content: ' ',
          provenance: invalidProvenance,
        ),
        mapDomainError: (_, __) => McpDomainError(
          code: 'RENDER_OWNER_CONTRACT',
          message: 'render owner returned unsafe output',
          severity: DiagnosticSeverity.error,
          origin: McpProvenanceSource.renderer,
          phase: 'render',
          provenance: provenance,
        ),
      );

      await expectLater(
        pipeline.render(
          const RenderSourceInput(source: 'objects: {}'),
          context,
        ),
        throwsA(
          isA<McpAuthoringFailure>().having(
            (failure) => failure.error.code,
            'code',
            'RENDER_OWNER_CONTRACT',
          ),
        ),
      );
    },
  );
}
