import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:path/path.dart' as p;

Future<void> main(List<String> args) async {
  const usage = 'Usage: dart run tool/list_api.dart [<path_to_output>]';
  if (args.any((arg) => arg == '--help' || arg == '-h')) {
    stdout.writeln(usage);
    return;
  }
  if (args.length > 1) {
    stderr.writeln(usage);
    exitCode = 64;
    return;
  }

  final paths = [
    p.join('lib', 'hierarchical_state_machine.dart'),
    p.join('lib', 'plant_uml.dart'),
  ];

  final filePath = p.canonicalize(paths[0]);
  final rootPath = p.dirname(p.dirname(filePath));

  final collection = AnalysisContextCollection(includedPaths: [rootPath]);
  final context = collection.contexts.first;

  final buffer = StringBuffer();

  for (final path in paths) {
    handleLibrary(
      (await context.currentSession.getResolvedLibrary(p.canonicalize(path)))
          as ResolvedLibraryResult,
      buffer,
    );
  }

  if (args.length == 1) {
    // Write directly to file to bypass shell redirection behavior.
    final file = File(args[0]);
    await file.writeAsString('$buffer', encoding: utf8, flush: true);
    print('API surface written to ${args[0]} with LF line endings.');
  } else {
    stdout.write('$buffer');
  }
}

void handleLibrary(ResolvedLibraryResult libraryResult, StringBuffer buffer) {
  final library = libraryResult.element;
  buffer.writeln('# PUBLIC API FOR `$library`');

  final publicNames = library.exportNamespace.definedNames2;
  final sortedNames = [...publicNames.keys]..sort();

  for (final name in sortedNames) {
    final element = publicNames[name]!;

    // Check kind instead of using 'is' types because EnumElement implements
    // InterfaceElement.
    switch (element.kind) {
      case .CLASS || .MIXIN:
        _writeInterface(name, element as InterfaceElement, buffer);
      case .ENUM:
        _writeEnum(name, element as EnumElement, buffer);
      case .EXTENSION:
        _writeExtension(name, element as ExtensionElement, buffer);
      case .FUNCTION:
        _writeTopLevelFunction(
          name,
          element as TopLevelFunctionElement,
          buffer,
        );
      case .GETTER:
        final getter = element as PropertyAccessorElement;
        buffer.writeln(
          '## Global Variable: `${getter.returnType.getDisplayString()} $name`',
        );
      case _:
        break;
    }
  }
}

int _byName(Element a, Element b) => a.name!.compareTo(b.name!);

void _writeCodeSection(
  StringBuffer buffer,
  String heading,
  List<String> lines,
) {
  if (lines.isEmpty) return;
  buffer.writeln('### $heading');
  buffer.writeln('```dart');
  buffer.writeln(lines.join('\n'));
  buffer.writeln('```');
}

void _writeConstructors(
  StringBuffer buffer,
  String name,
  ClassElement element,
) {
  final constructors = [
    for (final ctor in element.constructors)
      if (ctor.isPublic) ctor,
  ]..sort(_byName);

  _writeCodeSection(buffer, 'Constructors', [
    for (final ctor in constructors) _formatConstructor(name, ctor),
  ]);
}

String _formatConstructor(String className, ConstructorElement ctor) {
  final type = ctor.isFactory ? 'factory ' : '';
  // Clean up ".new" for unnamed constructors.
  final ctorName = (ctor.name == 'new' || ctor.name!.isEmpty)
      ? className
      : '$className.${ctor.name}';
  return '  $type$ctorName(${_formatParams(ctor.formalParameters)});';
}

void _writeFields(StringBuffer buffer, List<FieldElement> fields) {
  fields.sort(_byName);
  _writeCodeSection(buffer, 'Fields', [
    for (final field in fields)
      '  ${field.type.getDisplayString()} ${field.name};',
  ]);
}

void _writeMethods(StringBuffer buffer, List<MethodElement> methods) {
  final publicMethods = [
    for (final method in methods)
      if (method.isPublic && method.isOriginDeclaration) method,
  ]..sort(_byName);

  _writeCodeSection(buffer, 'Methods', [
    for (final method in publicMethods)
      '  ${method.returnType.getDisplayString()} ${method.name}'
          '(${_formatParams(method.formalParameters)});',
  ]);
}

void _writeInterface(
  String name,
  InterfaceElement element,
  StringBuffer buffer,
) {
  final kind = element.kind == .CLASS ? 'Class' : 'Mixin';
  buffer.writeln('## $kind: `$name`');

  if (element is ClassElement) {
    _writeConstructors(buffer, name, element);
  }

  _writeFields(buffer, [
    for (final field in element.fields)
      if (field.isPublic) field,
  ]);
  _writeMethods(buffer, element.methods);
}

void _writeEnum(String name, EnumElement element, StringBuffer buffer) {
  buffer.writeln('## Enum: `$name`');

  final values = [for (final c in element.constants) c.name].join(', ');
  buffer.writeln('### Values');
  buffer.writeln('`$values`');

  _writeFields(buffer, [
    for (final field in element.fields)
      if (field.isPublic && !field.isEnumConstant) field,
  ]);
  _writeMethods(buffer, element.methods);
}

void _writeExtension(
  String name,
  ExtensionElement element,
  StringBuffer buffer,
) {
  buffer.writeln(
    '## Extension: `$name` on `${element.extendedType.getDisplayString()}`',
  );

  final getters = [
    for (final getter in element.getters)
      if (getter.isPublic) getter,
  ]..sort(_byName);

  final setters = [
    for (final setter in element.setters)
      if (setter.isPublic) setter,
  ]..sort(_byName);

  _writeCodeSection(buffer, 'Fields / Accessors', [
    for (final getter in getters)
      '  ${getter.returnType.getDisplayString()} get ${getter.name};',
    for (final setter in setters)
      '  set ${setter.name}(${_formatParams(setter.formalParameters)});',
  ]);

  _writeMethods(buffer, element.methods);
}

void _writeTopLevelFunction(
  String name,
  TopLevelFunctionElement func,
  StringBuffer buffer,
) {
  buffer.writeln(
    '## Global Function: '
    '`${func.returnType.getDisplayString()} $name(${_formatParams(func.formalParameters)})`',
  );
}

String _formatParams(List<FormalParameterElement> parameters) {
  if (parameters.isEmpty) return '';

  final requiredPositional = <String>[];
  final optionalPositional = <String>[];
  final named = <String>[];

  for (final param in parameters) {
    final formatted = '${param.type.getDisplayString()} ${param.name}';
    if (param.isRequiredPositional) {
      requiredPositional.add(formatted);
    } else if (param.isOptionalPositional) {
      optionalPositional.add(formatted);
    } else if (param.isNamed) {
      final prefix = param.isRequiredNamed ? 'required ' : '';
      named.add('$prefix$formatted');
    }
  }

  final parts = [
    if (requiredPositional.isNotEmpty) requiredPositional.join(', '),
    if (optionalPositional.isNotEmpty) '[${optionalPositional.join(', ')}]',
    if (named.isNotEmpty) '{${named.join(', ')}}',
  ];

  return parts.join(', ');
}
