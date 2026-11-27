import 'dart:async';
import 'dart:convert';

import 'package:relgeo_mcp/relgeo_mcp.dart';
import 'package:test/test.dart';

const _specProvenance = McpProvenance(
  source: McpProvenanceSource.spec,
  sourceUrl: 'https://github.com/relgeo/spec',
  specVersion: '0.5',
  revision: 'test-spec-revision',
);

const _specSnapshot = SpecSnapshotMetadata(
  specVersion: '0.5',
  revision: 'test-spec-revision',
  digest: 'sha256:fixture',
  sourceUrl: 'https://github.com/relgeo/spec/tree/test-spec-revision/id',
  fileCount: 1,
);

RelGeoMcpToolHandlers _handlers({
  GetExamplesHandler? getExamples,
  CompleteSourceHandler? completeSource,
  ValidateSourceHandler? validateSource,
  RenderSourceHandler? renderSource,
}) => RelGeoMcpToolHandlers(
  findSyntax: (input) => FindSyntaxResult(
    query: input.query,
    matches: <SyntaxMatch>[
      SyntaxMatch(
        ruleId: 'core/objects',
        title: 'Objects',
        summary: 'Declare RelGeo objects.',
        provenance: _specProvenance,
      ),
    ],
  ),
  getSyntaxRule: (_) => const SyntaxRuleResult(
    documentation: DocumentationResult(
      title: 'Objects',
      content: 'objects: ...',
      provenance: DocumentationProvenance(
        source: DocumentationSource.spec,
        sourceUrl: 'https://github.com/relgeo/spec',
        specVersion: '0.5',
        revision: 'test-spec-revision',
      ),
    ),
  ),
  getExamples:
      getExamples ??
      (input) => ExamplesResult(
        examples: <ExampleResult>[
          ExampleResult(
            exampleId: input.exampleId ?? 'objects-minimal',
            title: 'Minimal objects',
            source: 'objects: {}',
            provenance: _specProvenance,
          ),
        ],
      ),
  completeSource:
      completeSource ??
      (_) => const CompletionResult(items: <CompletionProposal>[]),
  validateSource:
      validateSource ??
      (input) => ValidationResult(
        source: input.source,
        sourceKind: input.sourceKind,
        valid: true,
        specVersion: input.specVersion,
        diagnostics: const <RelGeoDiagnostic>[],
        provenance: _specProvenance,
      ),
  explainDiagnostic: (_) => const DiagnosticExplanationResult(
    documentation: DocumentationResult(
      title: 'Diagnostic',
      content: 'Read the source range and correct the value.',
      provenance: DocumentationProvenance(
        source: DocumentationSource.spec,
        sourceUrl: 'https://github.com/relgeo/spec',
        specVersion: '0.5',
        revision: 'test-spec-revision',
      ),
    ),
  ),
  renderSource:
      renderSource ??
      (_) => const RenderResult(
        format: RenderFormat.svg,
        content: '<svg />',
        provenance: _specProvenance,
      ),
);

class _Bridge implements RelGeoAgentBridge {
  _Bridge({this.applyResult});

  final DocumentEditResult Function(DocumentEditProposal proposal)? applyResult;

  @override
  Future<ActiveDocumentSnapshot?> getActiveDocument() async =>
      const ActiveDocumentSnapshot(
        documentId: 'doc-1',
        name: 'active.relgeo',
        source: 'objects: {}',
        revision: 3,
        dirty: true,
      );

  @override
  Future<List<DocumentDiagnostic>> getDiagnostics() async =>
      const <DocumentDiagnostic>[
        DocumentDiagnostic(
          code: 'RG001',
          message: 'Example diagnostic',
          severity: DiagnosticSeverity.warning,
          phase: 'validate',
          path: 'objects.example',
          origin: 'activeDocument',
          sourceRevision: 'doc-revision-3',
        ),
      ];

  @override
  Future<DocumentEditResult> applyDocumentEdit(
    DocumentEditProposal proposal,
  ) async =>
      applyResult?.call(proposal) ??
      DocumentEditResult.rejected(message: proposal.summary);

  @override
  Future<DocumentEditResult> applyDocumentEditGuarded(
    DocumentEditProposal proposal,
    McpCancellationToken cancellation,
  ) async {
    cancellation.throwIfCancelled();
    return applyDocumentEdit(proposal);
  }

  @override
  Future<DocumentEditResult> reviewDocumentEdit(
    DocumentEditProposal proposal,
  ) async => DocumentEditResult.review(
    proposal: proposal,
    snapshot: (await getActiveDocument())!,
  );
}

class _NoSessionBridge extends _Bridge {
  @override
  Future<ActiveDocumentSnapshot?> getActiveDocument() async => null;
}

class _CancellableBridge implements RelGeoAgentBridge {
  _CancellableBridge(this.gate);

  final Completer<void> gate;
  bool committed = false;

  @override
  Future<ActiveDocumentSnapshot?> getActiveDocument() async =>
      const ActiveDocumentSnapshot(
        documentId: 'doc-1',
        name: 'active.relgeo',
        source: 'objects: {}',
        revision: 3,
        dirty: true,
      );

  @override
  Future<List<DocumentDiagnostic>> getDiagnostics() async =>
      const <DocumentDiagnostic>[];

  @override
  Future<DocumentEditResult> applyDocumentEdit(
    DocumentEditProposal proposal,
  ) async => DocumentEditResult.applied(newRevision: 4);

  @override
  Future<DocumentEditResult> applyDocumentEditGuarded(
    DocumentEditProposal proposal,
    McpCancellationToken cancellation,
  ) async {
    cancellation.throwIfCancelled();
    await gate.future;
    cancellation.throwIfCancelled();
    committed = true;
    return DocumentEditResult.applied(newRevision: 4);
  }

  @override
  Future<DocumentEditResult> reviewDocumentEdit(
    DocumentEditProposal proposal,
  ) async => DocumentEditResult.review(
    proposal: proposal,
    snapshot: (await getActiveDocument())!,
  );
}

void main() {
  final specIndex = SpecSectionIndex.fromDocuments(
    snapshot: _specSnapshot,
    documents: const <SpecMarkdownDocument>[
      SpecMarkdownDocument(
        relativePath: 'geometry/14-geometry-objects.md',
        content: '''# 14. Geometry Objects

Status dokumen: `Normative`

## 14.3 Rect

Rect uses width and height.''',
      ),
    ],
  );

  test(
    'dispatcher lists typed tools and preserves input/result boundaries',
    () async {
      final dispatcher = RelGeoMcpToolDispatcher(_handlers());

      expect(dispatcher.listTools(), hasLength(7));
      final examples = dispatcher.listTools().singleWhere(
        (tool) => tool['name'] == 'relgeo_get_examples',
      );
      final schema = examples['inputSchema'] as Map<String, Object?>;
      expect(schema['additionalProperties'], isFalse);
      expect((schema['properties'] as Map)['maxResults'], isNotNull);

      final result = await dispatcher.call('relgeo_validate_source', {
        'source': 'objects: {}',
        'sourceKind': 'proposal',
        'specVersion': '0.5',
      });
      expect(result['sourceKind'], 'proposal');
      expect(result['valid'], isTrue);
    },
  );

  test('dispatcher echoes document identity on editor results', () async {
    final dispatcher = RelGeoMcpToolDispatcher(_handlers());
    final result = await dispatcher.call('relgeo_validate_source', {
      'source': 'objects: {}',
      'identity': <String, Object?>{
        'documentId': 'editor-1',
        'version': 3,
        'requestId': 'validate-3',
      },
    });

    expect(result['identity'], <String, Object>{
      'protocolVersion': '0.2',
      'documentId': 'editor-1',
      'version': 3,
      'requestId': 'validate-3',
      'specVersion': '0.5',
      'positionEncoding': 'utf-16',
    });
  });

  test('bounded authoring workflow preserves the owner chain', () async {
    final dispatcher = RelGeoMcpToolDispatcher(_handlers());

    final discovery = await dispatcher.call('relgeo_find_syntax', {
      'query': 'rectangle',
      'maxResults': 4,
    });
    final example = await dispatcher.call('relgeo_get_examples', {
      'exampleId': 'objects-minimal',
      'maxResults': 1,
    });
    final completion = await dispatcher.call('relgeo_complete_source', {
      'source': 'objects: {}',
      'position': <String, Object?>{'line': 0, 'character': 8},
      'maxResults': 4,
    });
    final validation = await dispatcher.call('relgeo_validate_source', {
      'source': 'objects: {}',
      'sourceKind': 'proposal',
      'validationTarget': 'semantic',
    });
    final explanation = await dispatcher.call('relgeo_explain_diagnostic', {
      'code': 'RG001',
    });
    final render = await dispatcher.call('relgeo_render_source', {
      'source': 'objects: {}',
    });

    expect((discovery['matches'] as List), isNotEmpty);
    expect((example['examples'] as List), hasLength(1));
    expect(completion['items'], isA<List<Object?>>());
    expect(validation['sourceKind'], 'proposal');
    expect(
      ((validation['provenance'] as Map)['revision']),
      'test-spec-revision',
    );
    expect(
      ((explanation['documentation'] as Map)['provenance'] as Map)['source'],
      'spec',
    );
    expect(render['format'], 'svg');
    expect((render['provenance'] as Map)['revision'], 'test-spec-revision');
  });

  test('dispatcher preserves an explicit render sheet target', () async {
    final dispatcher = RelGeoMcpToolDispatcher(
      _handlers(
        renderSource: (_) => const RenderResult(
          format: RenderFormat.svg,
          content: '<svg />',
          provenance: _specProvenance,
        ),
      ),
    );

    final result = await dispatcher.call('relgeo_render_source', {
      'source': 'objects: {}',
      'sheetId': 'sheet-a',
    });

    expect(result['sheetId'], 'sheet-a');
  });

  test('dispatcher rejects an owner render result for another sheet', () async {
    final dispatcher = RelGeoMcpToolDispatcher(
      _handlers(
        renderSource: (_) => const RenderResult(
          format: RenderFormat.svg,
          content: '<svg />',
          provenance: _specProvenance,
          sheetId: 'sheet-b',
        ),
      ),
    );

    await expectLater(
      dispatcher.call('relgeo_render_source', {
        'source': 'objects: {}',
        'sheetId': 'sheet-a',
      }),
      throwsA(
        isA<McpDispatchException>().having(
          (error) => error.category,
          'category',
          McpErrorCategory.ownerContract,
        ),
      ),
    );
  });

  test(
    'dispatcher preserves and guards an explicit render view target',
    () async {
      final dispatcher = RelGeoMcpToolDispatcher(
        _handlers(
          renderSource: (_) => const RenderResult(
            format: RenderFormat.svg,
            content: '<svg />',
            provenance: _specProvenance,
            sheetId: 'sheet-a',
            viewId: 'view-a',
          ),
        ),
      );

      final result = await dispatcher.call('relgeo_render_source', {
        'source': 'objects: {}',
        'sheetId': 'sheet-a',
        'viewId': 'view-a',
      });
      expect(result['sheetId'], 'sheet-a');
      expect(result['viewId'], 'view-a');

      final mismatched = RelGeoMcpToolDispatcher(
        _handlers(
          renderSource: (_) => const RenderResult(
            format: RenderFormat.svg,
            content: '<svg />',
            provenance: _specProvenance,
            viewId: 'view-b',
          ),
        ),
      );
      await expectLater(
        mismatched.call('relgeo_render_source', {
          'source': 'objects: {}',
          'viewId': 'view-a',
        }),
        throwsA(
          isA<McpDispatchException>().having(
            (error) => error.category,
            'category',
            McpErrorCategory.ownerContract,
          ),
        ),
      );
    },
  );

  test(
    'dispatcher rejects an example explicitly marked semantically invalid',
    () async {
      final dispatcher = RelGeoMcpToolDispatcher(
        _handlers(
          getExamples: (_) => const ExamplesResult(
            examples: <ExampleResult>[
              ExampleResult(
                exampleId: 'invalid',
                title: 'Invalid',
                source: 'objects: {}',
                semanticallyValid: false,
                provenance: _specProvenance,
              ),
            ],
          ),
        ),
      );

      await expectLater(
        dispatcher.call('relgeo_get_examples', {'exampleId': 'invalid'}),
        throwsA(
          isA<McpDispatchException>().having(
            (error) => error.category,
            'category',
            McpErrorCategory.ownerContract,
          ),
        ),
      );
    },
  );

  test('dispatcher rejects invalid arguments before invoking owners', () async {
    final dispatcher = RelGeoMcpToolDispatcher(_handlers());

    await expectLater(
      dispatcher.call('relgeo_find_syntax', {
        'query': 'objects',
        'maxResults': 0,
      }),
      throwsA(
        isA<McpDispatchException>().having(
          (error) => error.code,
          'code',
          -32602,
        ),
      ),
    );
    await expectLater(
      dispatcher.call('relgeo_find_syntax', {
        'query': 'objects',
        'unexpected': true,
      }),
      throwsA(isA<McpDispatchException>()),
    );
    await expectLater(
      dispatcher.call('unknown_tool', const <String, Object?>{}),
      throwsA(
        isA<McpDispatchException>().having(
          (error) => error.code,
          'code',
          -32601,
        ),
      ),
    );
    await expectLater(
      dispatcher.call('relgeo_find_syntax', <Object, Object?>{1: 'objects'}),
      throwsA(isA<McpDispatchException>()),
    );
    await expectLater(
      dispatcher.call('relgeo_validate_source', {
        'source': 'objects: {}',
        'validationTarget': 'not-a-target',
      }),
      throwsA(
        isA<McpDispatchException>().having(
          (error) => error.category,
          'category',
          McpErrorCategory.invalidRequest,
        ),
      ),
    );
    await expectLater(
      dispatcher.call('relgeo_validate_source', {
        'source': 'objects: {}',
        'identity': {
          'documentId': 'doc-1',
          'version': 1,
          'requestId': 'req-1',
          'specVersion': '0.6',
        },
      }),
      throwsA(
        isA<McpDispatchException>()
            .having(
              (error) => error.category,
              'category',
              McpErrorCategory.invalidRequest,
            )
            .having(
              (error) => error.data?['identitySpecVersion'],
              'identity spec version',
              '0.6',
            ),
      ),
    );
  });

  test(
    'read-only executors reject owner results outside bounds or provenance',
    () async {
      final oversizedExamples = RelGeoMcpToolDispatcher(
        _handlers(
          getExamples: (input) => ExamplesResult(
            examples: List<ExampleResult>.generate(
              input.maxResults + 1,
              (index) => ExampleResult(
                exampleId: 'example-$index',
                title: 'Example $index',
                source: 'version: 0.5',
                provenance: _specProvenance,
              ),
            ),
          ),
        ),
      );
      await expectLater(
        oversizedExamples.call('relgeo_get_examples', <String, Object?>{
          'query': 'rect',
          'maxResults': 1,
        }),
        throwsA(
          isA<McpDispatchException>()
              .having((error) => error.code, 'code', -32005)
              .having(
                (error) => error.data?['category'],
                'category',
                'owner-bounds',
              ),
        ),
      );

      final wrongRevision = RelGeoMcpToolDispatcher(
        _handlers(
          validateSource: (input) => ValidationResult(
            source: input.source,
            sourceKind: input.sourceKind,
            valid: true,
            specVersion: input.specVersion,
            diagnostics: const <RelGeoDiagnostic>[],
            provenance: const McpProvenance(
              source: McpProvenanceSource.core,
              sourceUrl: 'package:core',
              specVersion: '0.6',
              revision: 'different-revision',
            ),
          ),
        ),
      );
      await expectLater(
        wrongRevision.call('relgeo_validate_source', <String, Object?>{
          'source': 'objects: {}',
        }),
        throwsA(
          isA<McpDispatchException>()
              .having((error) => error.code, 'code', -32005)
              .having(
                (error) => error.data?['category'],
                'category',
                'owner-contract',
              ),
        ),
      );
    },
  );

  test(
    'example retrieval ranks relevant minimal examples deterministically',
    () async {
      final dispatcher = RelGeoMcpToolDispatcher(
        _handlers(
          getExamples: (_) => const ExamplesResult(
            examples: <ExampleResult>[
              ExampleResult(
                exampleId: 'rect-long',
                title: 'Rectangle width',
                source: 'rect width: 100 height: 100 color: blue',
                provenance: _specProvenance,
              ),
              ExampleResult(
                exampleId: 'generic',
                title: 'Generic object',
                source: 'object: {}',
                provenance: _specProvenance,
              ),
              ExampleResult(
                exampleId: 'rect-short',
                title: 'Rectangle width',
                source: 'rect width: 1',
                provenance: _specProvenance,
              ),
            ],
          ),
        ),
      );

      final result = await dispatcher.call(
        'relgeo_get_examples',
        <String, Object?>{'query': 'rect width', 'maxResults': 3},
      );
      final examples = (result['examples']! as List)
          .cast<Map<String, Object?>>();
      expect(examples.map((example) => example['exampleId']), <Object?>[
        'rect-short',
        'rect-long',
        'generic',
      ]);
    },
  );

  test(
    'completion adapter rejects oversized or mismatched owner results',
    () async {
      final oversized = RelGeoMcpToolDispatcher(
        _handlers(
          completeSource: (input) => CompletionResult(
            items: List<CompletionProposal>.generate(
              input.maxResults + 1,
              (index) => CompletionProposal(
                label: 'item-$index',
                insertText: 'item-$index',
                kind: 'keyword',
              ),
            ),
          ),
        ),
      );
      await expectLater(
        oversized.call('relgeo_complete_source', <String, Object?>{
          'source': 'rect',
          'position': <String, Object?>{'line': 0, 'character': 4},
          'maxResults': 1,
        }),
        throwsA(
          isA<McpDispatchException>()
              .having((error) => error.code, 'code', -32005)
              .having(
                (error) => error.data?['category'],
                'category',
                'owner-bounds',
              ),
        ),
      );

      final mismatchedIdentity = RelGeoMcpToolDispatcher(
        _handlers(
          completeSource: (_) => const CompletionResult(
            items: <CompletionProposal>[
              CompletionProposal(
                label: 'rect',
                insertText: 'rect',
                kind: 'keyword',
              ),
            ],
            identity: McpLanguageServiceIdentity(
              documentId: 'other-document',
              version: 7,
              requestId: 'other-request',
              specVersion: '0.5',
            ),
          ),
        ),
      );
      await expectLater(
        mismatchedIdentity.call('relgeo_complete_source', <String, Object?>{
          'source': 'rect',
          'position': <String, Object?>{'line': 0, 'character': 4},
          'identity': <String, Object?>{
            'documentId': 'active-document',
            'version': 3,
            'requestId': 'request-1',
            'specVersion': '0.5',
          },
        }),
        throwsA(
          isA<McpDispatchException>()
              .having((error) => error.code, 'code', -32005)
              .having(
                (error) => error.data?['category'],
                'category',
                'owner-contract',
              ),
        ),
      );
    },
  );

  test(
    'JSON-RPC router owns initialize, discovery, call, and read flow',
    () async {
      final router = RelGeoMcpJsonRpcRouter(
        dispatcher: RelGeoMcpToolDispatcher(_handlers()),
        resources: RelGeoMcpResourceStore(
          staticResources: <String, McpResourceContent>{
            'relgeo://spec/index': const McpResourceContent(
              uri: 'relgeo://spec/index',
              mimeType: 'text/plain',
              text: 'core/objects',
            ),
          },
        ),
      );

      final beforeInitialize = await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'tools/list',
      });
      expect((beforeInitialize?['error'] as Map)['code'], -32002);

      final unsupported = await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 99,
        'method': 'initialize',
        'params': <String, Object?>{'protocolVersion': 'unsupported'},
      });
      expect((unsupported?['error'] as Map)['code'], -32602);

      final initialize = await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 2,
        'method': 'initialize',
        'params': <String, Object?>{
          'protocolVersion': RelGeoMcpJsonRpcRouter.protocolVersion,
        },
      });
      expect(
        (initialize?['result'] as Map)['protocolVersion'],
        RelGeoMcpJsonRpcRouter.protocolVersion,
      );
      expect(router.initialized, isFalse);
      expect(
        await router.handle(<String, Object?>{
          'jsonrpc': '2.0',
          'method': 'notifications/initialized',
        }),
        isNull,
      );
      expect(router.initialized, isTrue);

      final tools = await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 3,
        'method': 'tools/list',
      });
      expect((tools?['result'] as Map)['tools'], hasLength(7));

      final call = await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 4,
        'method': 'tools/call',
        'params': <String, Object?>{
          'name': 'relgeo_validate_source',
          'arguments': <String, Object?>{'source': 'objects: {}'},
        },
      });
      expect((call?['result'] as Map)['isError'], isFalse);
      expect(
        ((call?['result'] as Map)['structuredContent'] as Map)['valid'],
        isTrue,
      );

      final read = await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 5,
        'method': 'resources/read',
        'params': <String, Object?>{'uri': 'relgeo://spec/index'},
      });
      expect(
        (((read?['result'] as Map)['contents'] as List).single as Map)['text'],
        'core/objects',
      );
    },
  );

  test(
    'protocol negotiation accepts the 2025-06-18 compatibility boundary',
    () async {
      final router = RelGeoMcpJsonRpcRouter(
        dispatcher: RelGeoMcpToolDispatcher(_handlers()),
        resources: RelGeoMcpResourceStore(
          staticResources: <String, McpResourceContent>{
            'relgeo://spec/index': const McpResourceContent(
              uri: 'relgeo://spec/index',
              mimeType: 'text/plain',
              text: 'core/objects',
            ),
          },
        ),
      );

      final initialize = await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'initialize',
        'params': <String, Object?>{
          'protocolVersion': '2025-06-18',
        },
      });

      expect((initialize?['result'] as Map)['protocolVersion'], '2025-06-18');
      expect(router.negotiatedProtocolVersion, '2025-06-18');
    },
  );

  test(
    'resource store serves pinned resources and guards active session',
    () async {
      final store = RelGeoMcpResourceStore(
        activeBridge: _Bridge(),
        staticResources: <String, McpResourceContent>{
          'relgeo://spec/index': const McpResourceContent(
            uri: 'relgeo://spec/index',
            mimeType: 'text/plain',
            text: 'core/objects',
            provenance: _specProvenance,
          ),
        },
      );

      expect(store.listResources(), hasLength(7));
      final spec = await store.read('relgeo://spec/index');
      expect(spec.provenance?.isNormative, isTrue);
      expect(
        (await store.read('relgeo://document/active')).text,
        contains('doc-1'),
      );
      expect(
        (await store.read('relgeo://document/active/diagnostics')).text,
        contains('RG001'),
      );
      await expectLater(
        store.read('relgeo://spec/rules/missing'),
        throwsA(isA<McpDispatchException>()),
      );
      await expectLater(
        store.read('relgeo://spec/../../etc/passwd'),
        throwsA(isA<McpDispatchException>()),
      );
    },
  );

  test(
    'dispatcher and resource store use the supplied full spec index',
    () async {
      final dispatcher = RelGeoMcpToolDispatcher(
        _handlers(),
        specIndex: specIndex,
      );
      expect(dispatcher.listTools(), hasLength(10));
      expect(dispatcher.listTools().first['name'], 'relgeo_get_capabilities');

      final search = await dispatcher.call('relgeo_search_spec', {
        'query': 'rect width',
      });
      expect(search['noResults'], isFalse);
      expect((search['matches'] as List), isNotEmpty);

      final section = await dispatcher.call('relgeo_get_spec_section', {
        'sectionId': 'geometry/14-geometry-objects.md#143-rect',
      });
      expect(
        (section['section'] as Map)['content'],
        contains('Rect uses width and height'),
      );
      final alias = await dispatcher.call('relgeo_find_syntax', {
        'query': 'rect',
      });
      expect(alias['noResults'], isFalse);

      final capabilities = await dispatcher.call(
        'relgeo_get_capabilities',
        const <String, Object?>{},
      );
      expect(capabilities['sourceOfTruth'], 'spec/id');
      expect(capabilities['specCoverage'], 'full spec/id Markdown snapshot');
      expect((capabilities['specSnapshot'] as Map)['digest'], 'sha256:fixture');

      final noResults = await dispatcher.call('relgeo_search_spec', {
        'query': 'not-in-the-fixture',
      });
      expect(noResults['noResults'], isTrue);
      expect(noResults['matches'], isEmpty);

      await expectLater(
        dispatcher.call('relgeo_search_spec', {
          'query': 'rect',
          'specVersion': '0.6',
        }),
        throwsA(
          isA<McpDispatchException>()
              .having((error) => error.code, 'code', -32602)
              .having(
                (error) => error.data?['availableSpecVersion'],
                'available version',
                '0.5',
              ),
        ),
      );
      await expectLater(
        dispatcher.call('relgeo_get_spec_section', {
          'sectionId': 'geometry/14-geometry-objects.md#143-rect',
          'specVersion': '0.6',
        }),
        throwsA(isA<McpDispatchException>()),
      );
      await expectLater(
        dispatcher.call('relgeo_get_spec_section', {
          'sectionId': 'geometry/missing.md#missing',
        }),
        throwsA(
          isA<McpDispatchException>()
              .having((error) => error.code, 'code', -32004)
              .having(
                (error) => error.data?['sectionId'],
                'section id',
                'geometry/missing.md#missing',
              ),
        ),
      );

      final store = RelGeoMcpResourceStore(specIndex: specIndex);
      expect(store.listResources(includeUnavailable: false), hasLength(1));
      expect(store.listResourceTemplates(), hasLength(1));
      expect(
        store.listResourceTemplates().single['uriTemplate'],
        relGeoSpecSectionResourceTemplate,
      );
      expect(
        (await store.read('relgeo://spec/index')).text,
        contains('143-rect'),
      );
      expect(
        (await store.read(
          'relgeo://spec/sections/geometry%2F14-geometry-objects.md%23143-rect',
        )).text,
        contains('Rect uses width and height'),
      );
      await expectLater(
        store.read('relgeo://spec/sections/geometry%2Fmissing.md%23missing'),
        throwsA(isA<McpDispatchException>()),
      );
    },
  );

  test(
    'spec-only dispatcher advertises only loaded retrieval capabilities',
    () {
      final dispatcher = RelGeoMcpToolDispatcher(null, specIndex: specIndex);
      final names = dispatcher.listTools().map((tool) => tool['name']);

      expect(
        names,
        containsAll(<String>[
          'relgeo_get_capabilities',
          'relgeo_search_spec',
          'relgeo_get_spec_section',
          'relgeo_find_syntax',
        ]),
      );
      expect(names, isNot(contains('relgeo_validate_source')));
    },
  );

  test(
    'desktop bridge keeps examples separate from normative retrieval',
    () async {
      final router = RelGeoMcpJsonRpcRouter(
        dispatcher: RelGeoMcpToolDispatcher(null, specIndex: specIndex),
        activeBridge: _Bridge(),
        resources: RelGeoMcpResourceStore(
          activeBridge: _Bridge(),
          specIndex: specIndex,
        ),
      );
      await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'initialize',
        'params': <String, Object?>{
          'protocolVersion': RelGeoMcpJsonRpcRouter.protocolVersion,
        },
      });
      await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'method': 'notifications/initialized',
      });

      final tools = await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 2,
        'method': 'tools/list',
      });
      expect(
        ((tools?['result'] as Map)['tools'] as List).map(
          (tool) => (tool as Map)['name'],
        ),
        contains('relgeo_get_examples'),
      );

      final examples = await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 3,
        'method': 'tools/call',
        'params': <String, Object?>{
          'name': 'relgeo_get_examples',
          'arguments': <String, Object?>{'query': 'square'},
        },
      });
      final example =
          (((examples?['result'] as Map)['structuredContent']
                          as Map)['examples']
                      as List)
                  .single
              as Map;
      expect((example['provenance'] as Map)['source'], 'example');
      expect((example['provenance'] as Map)['normative'], isFalse);

      final capabilities = await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 4,
        'method': 'tools/call',
        'params': <String, Object?>{
          'name': 'relgeo_get_capabilities',
          'arguments': const <String, Object?>{},
        },
      });
      expect(
        ((capabilities?['result'] as Map)['structuredContent'] as Map)['tools'],
        contains('relgeo_get_examples'),
      );
    },
  );

  test(
    'JSON-RPC full-spec boundary exposes tools, resources, and errors',
    () async {
      final router = RelGeoMcpJsonRpcRouter(
        dispatcher: RelGeoMcpToolDispatcher(_handlers(), specIndex: specIndex),
        resources: RelGeoMcpResourceStore(specIndex: specIndex),
      );

      final initialize = await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'initialize',
        'params': <String, Object?>{
          'protocolVersion': RelGeoMcpJsonRpcRouter.protocolVersion,
        },
      });
      expect((initialize?['result'] as Map)['serverInfo'], isNotNull);
      await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'method': 'notifications/initialized',
      });

      final tools = await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 2,
        'method': 'tools/list',
      });
      final listed = ((tools?['result'] as Map)['tools'] as List).cast<Map>();
      expect(
        listed.map((tool) => tool['name']),
        containsAll(<String>[
          'relgeo_search_spec',
          'relgeo_get_spec_section',
          'relgeo_find_syntax',
          'relgeo_get_capabilities',
        ]),
      );

      final search = await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 3,
        'method': 'tools/call',
        'params': <String, Object?>{
          'name': 'relgeo_search_spec',
          'arguments': <String, Object?>{'query': 'width'},
        },
      });
      final searchResult = search?['result'] as Map;
      expect(searchResult['isError'], isFalse);
      expect(
        ((searchResult['structuredContent'] as Map)['snapshot']
            as Map)['revision'],
        'test-spec-revision',
      );

      final mismatch = await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 4,
        'method': 'tools/call',
        'params': <String, Object?>{
          'name': 'relgeo_search_spec',
          'arguments': <String, Object?>{
            'query': 'width',
            'specVersion': '0.6',
          },
        },
      });
      expect((mismatch?['error'] as Map)['code'], -32602);
      expect(
        (mismatch?['error'] as Map)['category'],
        'unsupported-spec-version',
      );
      expect(
        ((mismatch?['error'] as Map)['data'] as Map)['availableSpecVersion'],
        '0.5',
      );
      expect(
        ((mismatch?['error'] as Map)['data'] as Map)['diagnosticCode'],
        'UNSUPPORTED_SPEC_VERSION',
      );

      final resourceList = await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 5,
        'method': 'resources/list',
      });
      expect(
        ((resourceList?['result'] as Map)['resources'] as List),
        hasLength(1),
      );

      final templateList = await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 6,
        'method': 'resources/templates/list',
      });
      final templates =
          ((templateList?['result'] as Map)['resourceTemplates'] as List);
      expect(templates, hasLength(1));
      expect(
        (templates.single as Map)['uriTemplate'],
        relGeoSpecSectionResourceTemplate,
      );
    },
  );

  test('no active session has a stable no-session wire category', () async {
    final router = RelGeoMcpJsonRpcRouter(
      activeBridge: _NoSessionBridge(),
      resources: RelGeoMcpResourceStore(activeBridge: _NoSessionBridge()),
    );
    await router.handle(<String, Object?>{
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'initialize',
      'params': <String, Object?>{
        'protocolVersion': RelGeoMcpJsonRpcRouter.protocolVersion,
      },
    });
    await router.handle(<String, Object?>{
      'jsonrpc': '2.0',
      'method': 'notifications/initialized',
    });

    final response = await router.handle(<String, Object?>{
      'jsonrpc': '2.0',
      'id': 2,
      'method': 'tools/call',
      'params': <String, Object?>{
        'name': 'relgeo_get_active_document',
        'arguments': const <String, Object?>{},
      },
    });
    expect((response?['error'] as Map)['category'], 'no-session');
  });

  test(
    'document edit tool is opt-in and applies through the active bridge',
    () async {
      final router = RelGeoMcpJsonRpcRouter(
        activeBridge: _Bridge(),
        allowDocumentEdits: true,
        resources: RelGeoMcpResourceStore(activeBridge: _Bridge()),
      );
      await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'initialize',
        'params': <String, Object?>{
          'protocolVersion': RelGeoMcpJsonRpcRouter.protocolVersion,
        },
      });
      await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'method': 'notifications/initialized',
      });

      final listed = await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 2,
        'method': 'tools/list',
      });
      expect(
        ((listed?['result'] as Map)['tools'] as List).cast<Map>().map(
          (tool) => tool['name'],
        ),
        contains('relgeo_apply_document_edit'),
      );

      final applied = await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 3,
        'method': 'tools/call',
        'params': <String, Object?>{
          'name': 'relgeo_apply_document_edit',
          'arguments': <String, Object?>{
            'baseDocumentId': 'doc-1',
            'baseRevision': 3,
            'summary': 'Replace a source token',
            'edits': <Object?>[
              <String, Object?>{
                'range': <String, Object?>{'start': 9, 'end': 11},
                'replacement': '[]',
              },
            ],
          },
        },
      });
      expect(
        ((applied?['result'] as Map)['structuredContent'] as Map)['status'],
        'rejected',
      );
    },
  );

  test(
    'review proposed patch is read-only and preserves the proposal',
    () async {
      final bridge = _Bridge();
      final router = RelGeoMcpJsonRpcRouter(
        activeBridge: bridge,
        allowDocumentEdits: true,
        resources: RelGeoMcpResourceStore(activeBridge: bridge),
      );
      await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'initialize',
        'params': <String, Object?>{
          'protocolVersion': RelGeoMcpJsonRpcRouter.protocolVersion,
        },
      });
      await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'method': 'notifications/initialized',
      });

      final response = await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 2,
        'method': 'tools/call',
        'params': <String, Object?>{
          'name': 'relgeo_review_proposed_patch',
          'arguments': <String, Object?>{
            'baseDocumentId': 'doc-1',
            'baseRevision': 3,
            'summary': 'Review a source token',
            'edits': <Object?>[
              <String, Object?>{
                'range': <String, Object?>{'start': 9, 'end': 11},
                'replacement': '[]',
              },
            ],
          },
        },
      });
      final output = ((response?['result'] as Map)['structuredContent'] as Map);
      expect(output['status'], 'review');
      expect((output['proposal'] as Map)['summary'], 'Review a source token');
      expect((output['snapshot'] as Map)['revision'], 3);
    },
  );

  test('edit result states remain distinct across the JSON-RPC wire', () async {
    final expected = <DocumentEditStatus, String>{
      DocumentEditStatus.applied: 'applied',
      DocumentEditStatus.noOp: 'no-op',
      DocumentEditStatus.stale: 'stale',
      DocumentEditStatus.rejected: 'rejected',
      DocumentEditStatus.failed: 'failed',
      DocumentEditStatus.cancelled: 'cancelled',
    };

    for (final entry in expected.entries) {
      final bridge = _Bridge(
        applyResult: (_) => DocumentEditResult(status: entry.key),
      );
      final router = RelGeoMcpJsonRpcRouter(
        activeBridge: bridge,
        allowDocumentEdits: true,
        resources: RelGeoMcpResourceStore(activeBridge: bridge),
      );
      await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'initialize',
        'params': <String, Object?>{
          'protocolVersion': RelGeoMcpJsonRpcRouter.protocolVersion,
        },
      });
      await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'method': 'notifications/initialized',
      });

      final response = await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 2,
        'method': 'tools/call',
        'params': <String, Object?>{
          'name': 'relgeo_apply_document_edit',
          'arguments': <String, Object?>{
            'baseDocumentId': 'doc-1',
            'baseRevision': 3,
            'summary': 'Wire result state',
            'edits': <Object?>[
              <String, Object?>{
                'range': <String, Object?>{'start': 9, 'end': 11},
                'replacement': '[]',
              },
            ],
          },
        },
      });

      expect(
        ((response?['result'] as Map)['structuredContent'] as Map)['status'],
        entry.value,
        reason: entry.key.name,
      );
    }
  });

  test('cancelled edit cannot commit after the abort boundary', () async {
    final gate = Completer<void>();
    final bridge = _CancellableBridge(gate);
    final router = RelGeoMcpJsonRpcRouter(
      activeBridge: bridge,
      allowDocumentEdits: true,
      resources: RelGeoMcpResourceStore(activeBridge: bridge),
    );
    await router.handle(<String, Object?>{
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'initialize',
      'params': <String, Object?>{
        'protocolVersion': RelGeoMcpJsonRpcRouter.protocolVersion,
      },
    });
    await router.handle(<String, Object?>{
      'jsonrpc': '2.0',
      'method': 'notifications/initialized',
    });

    final pending = router.handle(<String, Object?>{
      'jsonrpc': '2.0',
      'id': 7,
      'method': 'tools/call',
      'params': <String, Object?>{
        'name': 'relgeo_apply_document_edit',
        'arguments': <String, Object?>{
          'baseDocumentId': 'doc-1',
          'baseRevision': 3,
          'summary': 'Cancelled change',
          'edits': <Object?>[
            <String, Object?>{
              'range': <String, Object?>{'start': 9, 'end': 11},
              'replacement': '[]',
            },
          ],
        },
      },
    });
    await Future<void>.delayed(Duration.zero);
    await router.handle(<String, Object?>{
      'jsonrpc': '2.0',
      'method': 'notifications/cancelled',
      'params': <String, Object?>{
        'requestId': 7,
        'reason': 'client disconnected',
      },
    });
    gate.complete();

    final response = await pending;
    expect((response?['error'] as Map)['code'], -32800);
    expect((response?['error'] as Map)['data'], <String, Object?>{
      'category': 'request-cancelled',
    });
    expect(bridge.committed, isFalse);
  });

  test(
    'stopping the router cancels pending edits before they commit',
    () async {
      final gate = Completer<void>();
      final bridge = _CancellableBridge(gate);
      final router = RelGeoMcpJsonRpcRouter(
        activeBridge: bridge,
        allowDocumentEdits: true,
        resources: RelGeoMcpResourceStore(activeBridge: bridge),
      );
      await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'initialize',
        'params': <String, Object?>{
          'protocolVersion': RelGeoMcpJsonRpcRouter.protocolVersion,
        },
      });
      await router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'method': 'notifications/initialized',
      });
      final pending = router.handle(<String, Object?>{
        'jsonrpc': '2.0',
        'id': 8,
        'method': 'tools/call',
        'params': <String, Object?>{
          'name': 'relgeo_apply_document_edit',
          'arguments': <String, Object?>{
            'baseDocumentId': 'doc-1',
            'baseRevision': 3,
            'summary': 'Stopped change',
            'edits': <Object?>[
              <String, Object?>{
                'range': <String, Object?>{'start': 9, 'end': 11},
                'replacement': '[]',
              },
            ],
          },
        },
      });
      await Future<void>.delayed(Duration.zero);
      router.cancelPendingRequests();
      gate.complete();

      final response = await pending;
      expect((response?['error'] as Map)['code'], -32800);
      expect(bridge.committed, isFalse);
    },
  );

  test('canonical retrieval reports unavailable without a snapshot', () async {
    final dispatcher = RelGeoMcpToolDispatcher(_handlers());
    await expectLater(
      dispatcher.call('relgeo_search_spec', {'query': 'rect'}),
      throwsA(
        isA<McpDispatchException>()
            .having((error) => error.code, 'code', -32001)
            .having(
              (error) => error.data?['required'],
              'required snapshot marker',
              'pinned local Markdown snapshot',
            ),
      ),
    );

    final failedOwner = RelGeoMcpToolDispatcher(
      _handlers(validateSource: (_) => throw StateError('owner detail')),
    );
    await expectLater(
      failedOwner.call('relgeo_validate_source', <String, Object?>{
        'source': 'objects: {}',
      }),
      throwsA(
        isA<McpDispatchException>()
            .having((error) => error.code, 'code', -32006)
            .having(
              (error) => error.data?['category'],
              'category',
              'owner-failure',
            ),
      ),
    );
  });

  test(
    'diagnostic catalog resources carry versioned cache identity and TTL',
    () async {
      var now = DateTime.utc(2026, 11, 3, 10);
      final cache = McpResourceCache(clock: () => now);
      const catalog = McpDiagnosticCatalog(
        specVersion: '0.5',
        revision: 'diagnostic-rev-1',
        digest: 'sha256:diagnostics-1',
        sourceUrl: 'https://github.com/relgeo/spec/tree/diagnostic-rev-1/id',
        entries: <McpDiagnosticDefinition>[
          McpDiagnosticDefinition(
            code: 'INVALID_OBJECT_TYPE',
            title: 'Invalid object type',
            explanation: 'Use a type declared by the RelGeo specification.',
            severity: DiagnosticSeverity.error,
          ),
        ],
      );
      final store = RelGeoMcpResourceStore(
        diagnosticCatalog: catalog,
        cache: cache,
      );

      final first = await store.read('relgeo://diagnostics/catalog');
      final firstJson = jsonDecode(first.text) as Map<String, Object?>;
      expect(firstJson['revision'], 'diagnostic-rev-1');
      expect(first.provenance?.digest, 'sha256:diagnostics-1');
      expect(first.cacheIdentity?.state, 'bundled');
      expect(first.cacheIdentity?.expiresAt.isAfter(now), isTrue);

      final second = await store.read('relgeo://diagnostics/catalog');
      expect(second.cacheIdentity?.revision, 'diagnostic-rev-1');
      expect(
        cache.read(
          'relgeo://diagnostics/catalog',
          revision: 'diagnostic-rev-other',
        ),
        isNull,
      );
      expect(
        () => cache.put(
          first,
          specVersion: '0.5',
          revision: 'diagnostic-rev-1',
          digest: 'sha256:diagnostics-1',
          ttl: const Duration(days: 2),
        ),
        throwsArgumentError,
      );
      now = now.add(const Duration(minutes: 16));
      expect(cache.read('relgeo://diagnostics/catalog'), isNull);
    },
  );

  test('server session is explicitly enabled and revokes tokens on stop', () {
    final session = McpServerSession(
      policy: const McpSecurityPolicy(enabled: true),
    );
    expect(session.isRunning, isFalse);
    session.start();
    final token = session.issueToken(permission: McpPermission.readOnly);
    expect(
      session.authorize(
        token.value,
        requiredPermission: McpPermission.readOnly,
      ),
      isNotNull,
    );
    expect(
      session.authorize(
        token.value,
        requiredPermission: McpPermission.readWrite,
      ),
      isNull,
    );
    session.stop();
    expect(session.isRunning, isFalse);
    expect(
      session.authorize(
        token.value,
        requiredPermission: McpPermission.readOnly,
      ),
      isNull,
    );
  });
}
