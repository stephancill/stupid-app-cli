import Foundation

/// Writes `Metadata.appintents` from the compiler's const-values on hosts without Xcode,
/// where `appintentsmetadataprocessor` can't run.
///
/// It covers the declarations whose encoding was checked against metadata Apple's processor
/// produced: App Intents with literal titles and entity parameters, entities, plain entity
/// queries and App Shortcuts. Anything else throws, naming the declaration, because a wrong
/// or missing entry makes the system ignore the intent without an error.
struct AppIntentsMetadataWriter {
  /// The processor release whose format this writes. iOS reads it from `version.json` and
  /// the `generator` entry, so it names the format's version, not this tool.
  private static let toolsVersion = "17B100"

  private struct ConstType: Decodable {
    var typeName: String
    var mangledTypeName: String?
    var conformances: [String]?
    var associatedTypeAliases: [Alias]?
    var properties: [Property]?
    var availabilityAttributes: [ConstJSON]?

    /// Its App Intents protocols, without the module's name.
    var intentsProtocols: [String] {
      (conformances ?? [])
        .filter { $0.hasPrefix("AppIntents.") }
        .map { String($0.dropFirst("AppIntents.".count)) }
        .sorted()
    }
    var name: String { typeName.split(separator: ".").last.map(String.init) ?? typeName }
    func conforms(to name: String) -> Bool { intentsProtocols.contains(name) }
    func staticProperty(_ label: String) -> Property? {
      properties?.first { $0.label == label && $0.isStatic == "true" }
    }
  }

  private struct Alias: Decodable {
    var typeAliasName: String
    var substitutedTypeName: String
    var opaqueTypeProtocolRequirements: [String]?
  }

  private struct Property: Decodable {
    var label: String
    var type: String
    var isStatic: String
    var valueKind: String
    var value: ConstJSON?
    var constant: ConstJSON { .object(["valueKind": .string(valueKind), "value": value ?? .null]) }
  }

  /// A const-value: `valueKind` says how to read `value`.
  enum ConstJSON: Decodable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([ConstJSON])
    case object([String: ConstJSON])

    init(from decoder: Decoder) throws {
      let container = try decoder.singleValueContainer()
      if container.decodeNil() {
        self = .null
      } else if let value = try? container.decode(Bool.self) {
        self = .bool(value)
      } else if let value = try? container.decode(Double.self) {
        self = .number(value)
      } else if let value = try? container.decode(String.self) {
        self = .string(value)
      } else if let value = try? container.decode([ConstJSON].self) {
        self = .array(value)
      } else {
        self = .object(try container.decode([String: ConstJSON].self))
      }
    }

    subscript(key: String) -> ConstJSON? {
      if case .object(let fields) = self { fields[key] } else { nil }
    }
    var string: String? { if case .string(let value) = self { value } else { nil } }
    var array: [ConstJSON]? { if case .array(let value) = self { value } else { nil } }
    var kind: String? { self["valueKind"]?.string }
    /// The text of a plain string literal.
    var literal: String? { kind == "RawLiteral" ? self["value"]?.string : nil }
    /// The arguments of an initializer call, by label.
    var arguments: [String: ConstJSON]? {
      guard kind == "InitCall", let arguments = self["value"]?["arguments"]?.array else {
        return nil
      }
      var byLabel: [String: ConstJSON] = [:]
      for argument in arguments { byLabel[argument["label"]?.string ?? ""] = argument }
      return byLabel
    }
  }

  private let types: [ConstType]

  init(constValueFiles: [URL]) throws {
    types = try constValueFiles.flatMap {
      try JSONDecoder().decode([ConstType].self, from: Data(contentsOf: $0))
    }.sorted { $0.typeName < $1.typeName }
  }

  func write(to bundleDirectory: URL) throws {
    let metadata = try extract()
    let directory = bundleDirectory.appendingPathComponent(
      "Metadata.appintents", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try JSONSerialization.data(withJSONObject: metadata, options: [.sortedKeys])
      .write(to: directory.appendingPathComponent("extract.actionsdata"))
    try JSONSerialization.data(
      withJSONObject: ["toolsVersion": Self.toolsVersion, "version": "3.0"],
      options: [.sortedKeys]
    ).write(to: directory.appendingPathComponent("version.json"))
  }

  /// The contents of `extract.actionsdata`.
  func extract() throws -> [String: Any] {
    var actions: [String: Any] = [:]
    var entities: [String: Any] = [:]
    var queries: [String: Any] = [:]
    var shortcuts: [Any] = []
    var provider: String?

    for type in types where !type.intentsProtocols.isEmpty {
      guard type.availabilityAttributes?.isEmpty ?? true else {
        throw unsupported(type, "an @available attribute")
      }
      if type.conforms(to: "AppIntent") {
        guard actions.updateValue(try action(type), forKey: type.name) == nil else {
          throw unsupported(type, "a name another App Intent in the module has")
        }
      } else if type.conforms(to: "AppEntity") {
        guard entities.updateValue(try entity(type), forKey: type.name) == nil else {
          throw unsupported(type, "a name another entity in the module has")
        }
      } else if type.conforms(to: "EntityQuery") {
        guard queries.updateValue(try query(type), forKey: type.name) == nil else {
          throw unsupported(type, "a name another query in the module has")
        }
      } else if type.conforms(to: "AppShortcutsProvider") {
        guard provider == nil else {
          throw unsupported(type, "a second App Shortcuts provider")
        }
        provider = try mangledName(type)
        shortcuts = try appShortcuts(type)
      } else {
        throw unsupported(type, "conformance to \(type.intentsProtocols.joined(separator: ", "))")
      }
    }

    var metadata: [String: Any] = [
      "actions": actions,
      "assistantEntities": [Any](),
      "assistantIntentNegativePhrases": [Any](),
      "assistantIntents": [Any](),
      "autoShortcuts": shortcuts,
      "entities": entities,
      "enums": [Any](),
      "generator": ["name": "xcode-tools", "version": Self.toolsVersion],
      "negativePhrases": [Any](),
      "queries": queries,
      "shortcutTileColor": 14,
      "version": 1,
    ]
    metadata["autoShortcutProviderMangledName"] = provider
    return metadata
  }

  // MARK: - Intents

  /// The protocols that make the system treat an intent specially, by its identifier for them.
  private static let systemProtocols = [
    "AudioRecordingIntent": "com.apple.link.systemProtocol.AudioRecording",
    "LiveActivityIntent": "com.apple.link.systemProtocol.SessionStarting",
    "WidgetConfigurationIntent": "com.apple.link.systemProtocol.WidgetConfiguration",
  ]
  private static let plainProtocols: Set<String> = [
    "AppIntent", "PersistentlyIdentifiable", "SystemIntent", "_SupportsAppDependencies",
  ]
  /// `AppIntent`'s customizable static requirements this doesn't encode.
  private static let unsupportedIntentProperties = [
    "authenticationPolicy", "parameterSummary", "persistentIdentifier", "supportedModes",
  ]

  private func action(_ type: ConstType) throws -> [String: Any] {
    try requireProtocols(
      type, within: Self.plainProtocols.union(Self.systemProtocols.keys))
    for label in Self.unsupportedIntentProperties where type.staticProperty(label) != nil {
      throw unsupported(type, "'\(label)'")
    }
    let protocols = type.intentsProtocols.compactMap { Self.systemProtocols[$0] }
    let protocolMetadata = protocols.flatMap { [$0, ["empty": [String: Any]()]] as [Any] }
    let mangled = try mangledName(type)
    let opensApp = try flag(type, "openAppWhenRun", default: false)
    let discoverable = try flag(type, "isDiscoverable", default: true)

    var action: [String: Any] = [
      "assistantDefinedSchemaTraits": [Any](),
      "assistantDefinedSchemas": [Any](),
      "authenticationPolicy": 0,
      "availabilityAnnotations": Self.anyAvailability,
      "effectiveBundleIdentifiers": [Any](),
      "fullyQualifiedTypeName": type.typeName,
      "identifier": type.name,
      "isAuthPolExplicit": false,
      // A widget's configuration isn't an action people can run.
      "isDiscoverable": discoverable && !type.conforms(to: "WidgetConfigurationIntent"),
      "mangledTypeName": mangled,
      "mangledTypeNameByBundleIdentifier": [String: Any](),
      "mangledTypeNameByBundleIdentifierV2": [String: Any](),
      "mangledTypeNameV2": mangled,
      "openAppWhenRun": opensApp,
      "outputFlags": try outputFlags(type),
      "parameters": try (type.properties ?? [])
        .filter { $0.isStatic == "false" && $0.label.hasPrefix("_") }
        .compactMap { try parameter($0, of: type) },
      "presentationStyle": 0,
      "requiredCapabilities": [Any](),
      "supportedModes": opensApp ? 2 : 1,
      "systemProtocolMetadata": protocolMetadata,
      "systemProtocolMetadataV2": protocolMetadata,
      "systemProtocols": protocols,
      "title": try text(type.staticProperty("title")?.constant, "'title'", of: type),
      "typeSpecificMetadata": [Any](),
      "visibilityMetadata": Self.visibility(discoverable: discoverable),
    ]
    if let description = type.staticProperty("description"), description.valueKind != "NilLiteral" {
      action["descriptionMetadata"] = [
        "descriptionText": try text(description.constant, "'description'", of: type),
        "searchKeywords": [Any](),
      ]
    }
    return action
  }

  /// What the intent returns: 8 for one that never runs (a widget's configuration), 0 for
  /// one that returns no value, dialog or view.
  private func outputFlags(_ type: ConstType) throws -> Int {
    let result = type.associatedTypeAliases?.first { $0.typeAliasName == "PerformResult" }
    switch (result?.substitutedTypeName, result?.opaqueTypeProtocolRequirements) {
    case ("Swift.Never", _):
      return 8
    case (_, ["AppIntents.IntentResult"]),
      ("AppIntents.IntentResultContainer<Swift.Never, Swift.Never, Swift.Never, Swift.Never>", _):
      return 0
    default:
      throw unsupported(type, "a perform() that returns a value, dialog, view or intent")
    }
  }

  private func parameter(_ property: Property, of type: ConstType) throws -> [String: Any]? {
    guard var valueType = Self.genericArgument(of: property.type, "AppIntents.IntentParameter")
    else {
      // `@Dependency` and other wrappers that aren't part of the intent's interface.
      if property.type.hasPrefix("AppIntents."),
        !property.type.hasPrefix("AppIntents.AppDependency<")
      {
        throw unsupported(type, "'\(property.label.dropFirst())', a \(property.type)")
      }
      return nil
    }
    let name = String(property.label.dropFirst())
    let wrapped = Self.genericArgument(of: valueType, "Swift.Optional")
    valueType = wrapped ?? valueType
    guard
      let entity = types.first(where: { $0.typeName == valueType && $0.conforms(to: "AppEntity") })
    else {
      throw unsupported(type, "the parameter '\(name)' of type \(valueType)")
    }
    guard let arguments = property.constant.arguments else {
      throw unsupported(type, "how the parameter '\(name)' is declared")
    }
    // An omitted argument is nil, except `inputConnectionBehavior`, whose default isn't a constant.
    for (label, argument) in arguments
    where label != "title" && argument.kind != "NilLiteral"
      && !(label == "inputConnectionBehavior" && argument.kind == "Runtime")
    {
      throw unsupported(type, "'\(label)' of the parameter '\(name)'")
    }
    return [
      "capabilities": 0,
      "dynamicOptionsSupport": 1,
      "inputConnectionBehavior": 0,
      "isInput": false,
      "isOptional": wrapped != nil,
      "name": name,
      "resolvableInputTypes": [Any](),
      "title": try text(arguments["title"], "the title of the parameter '\(name)'", of: type),
      "typeSpecificMetadata": [Any](),
      "valueType": Self.entityValue(entity.name),
    ]
  }

  // MARK: - Entities and queries

  private func entity(_ type: ConstType) throws -> [String: Any] {
    try requireProtocols(
      type,
      within: [
        "AppEntity", "AppValue", "DisplayRepresentable", "InstanceDisplayRepresentable",
        "PersistentlyIdentifiable", "TypeDisplayRepresentable", "_IntentValue",
      ])
    if let property = type.properties?.first(where: {
      $0.isStatic == "false" && $0.label.hasPrefix("_") && $0.type.hasPrefix("AppIntents.")
    }) {
      throw unsupported(type, "the entity property '\(property.label.dropFirst())'")
    }
    guard
      let query = type.associatedTypeAliases?.first(where: { $0.typeAliasName == "DefaultQuery" })
    else { throw unsupported(type, "an unknown default query") }

    let representation = type.staticProperty("typeDisplayRepresentation")?.constant
    var name = representation
    if let arguments = representation?.arguments {
      guard arguments.allSatisfy({ $0.key == "name" || $0.value.kind == "NilLiteral" }) else {
        throw unsupported(type, "a 'typeDisplayRepresentation' with more than a name")
      }
      name = arguments["name"]
    }
    let displayName = try text(name, "'typeDisplayRepresentation'", of: type)
    return [
      "assistantDefinedSchemas": [Any](),
      "availabilityAnnotations": Self.anyAvailability,
      "defaultQueryIdentifier": query.substitutedTypeName,
      "displayTypeName": displayName,
      "effectiveBundleIdentifiers": [Any](),
      "fullyQualifiedTypeName": type.typeName,
      "mangledTypeName": try mangledName(type),
      "mangledTypeNameByBundleIdentifier": [String: Any](),
      "numericFormatTypeName": displayName,
      "properties": [Any](),
      "requiredCapabilities": [Any](),
      "systemProtocolMetadata": [Any](),
      "systemProtocolMetadataV2": [Any](),
      "transient": false,
      "typeName": type.name,
      "visibilityMetadata": Self.visibility(discoverable: true),
    ]
  }

  private func query(_ type: ConstType) throws -> [String: Any] {
    try requireProtocols(
      type,
      within: [
        "DynamicOptionsProvider", "EntityQuery", "PersistentlyIdentifiable",
        "_SupportsAppDependencies",
      ])
    if let property = type.properties?.first(where: {
      $0.type.hasPrefix("AppIntents.") && !$0.type.hasPrefix("AppIntents.AppDependency<")
    }) {
      throw unsupported(type, "'\(property.label)', a \(property.type)")
    }
    let entityName = type.associatedTypeAliases?
      .first { $0.typeAliasName == "Entity" }?.substitutedTypeName
    guard let entity = types.first(where: { $0.typeName == entityName }) else {
      throw unsupported(type, "an entity from another module")
    }
    let isDefault =
      entity.associatedTypeAliases?.contains {
        $0.typeAliasName == "DefaultQuery" && $0.substitutedTypeName == type.typeName
      } ?? false
    return [
      "availabilityAnnotations": Self.anyAvailability,
      "capabilities": 2,
      "defaultQueryForEntity": isDefault,
      "effectiveBundleIdentifiers": [Any](),
      "entityType": entity.name,
      "fullyQualifiedIdentifier": type.typeName,
      "identifier": type.name,
      "mangledTypeName": try mangledName(type),
      "mangledTypeNameByBundleIdentifier": [String: Any](),
      "parameters": [Any](),
      "queryType": type.name,
      "resultValueType": Self.entityValue(entity.name),
      "sortingOptions": [Any](),
      "visibilityMetadata": Self.visibility(discoverable: true),
    ]
  }

  // MARK: - App Shortcuts

  private func appShortcuts(_ type: ConstType) throws -> [[String: Any]] {
    try requireProtocols(type, within: ["AppShortcutsProvider"])
    for label in ["negativePhrases", "shortcutTileColor"] where type.staticProperty(label) != nil {
      throw unsupported(type, "'\(label)'")
    }
    guard let property = type.staticProperty("appShortcuts") else {
      throw unsupported(type, "a missing 'appShortcuts'")
    }
    let elements: [ConstJSON]
    switch property.valueKind {
    case "Builder":
      elements = try (property.value?["members"]?.array ?? []).map { member in
        guard member["kind"]?.string == "buildExpression", let element = member["element"] else {
          throw unsupported(type, "a condition or loop in 'appShortcuts'")
        }
        return element
      }
    case "Array":
      elements = property.value?.array ?? []
    default:
      throw unsupported(type, "how 'appShortcuts' is written")
    }
    return try elements.map { element in
      guard let arguments = element.arguments,
        let intentName = arguments["intent"]?["type"]?.string,
        let intent = types.first(where: {
          $0.typeName == intentName && $0.conforms(to: "AppIntent")
        }),
        let phrases = arguments["phrases"], phrases.kind == "Array",
        let image = arguments["systemImageName"]?.literal
      else { throw unsupported(type, "how an App Shortcut is written") }
      for (label, argument) in arguments
      where !["intent", "phrases", "shortTitle", "systemImageName"].contains(label)
        && argument.kind != "NilLiteral"
      {
        throw unsupported(type, "'\(label)' of an App Shortcut")
      }
      return [
        "actionIdentifier": intent.name,
        "availabilityAnnotations": Self.anyAvailability,
        "phraseTemplates": try (phrases["value"]?.array ?? []).map { try phrase($0, of: type) },
        "shortTitle": try text(arguments["shortTitle"], "an App Shortcut's 'shortTitle'", of: type),
        "systemImageName": image,
      ]
    }
  }

  /// A phrase with the app's name where the source interpolates `\(.applicationName)`.
  private func phrase(_ constant: ConstJSON, of type: ConstType) throws -> [String: Any] {
    if let literal = constant.literal { return Self.localized(literal) }
    guard constant.kind == "InterpolatedStringLiteral",
      let segments = constant["value"]?["segments"]?.array
    else { throw unsupported(type, "how an App Shortcut phrase is written") }
    return Self.localized(
      try segments.map { segment in
        if let literal = segment.literal { return literal }
        guard segment.kind == "Enum", segment["value"]?["name"]?.string == "applicationName" else {
          throw unsupported(type, "an App Shortcut phrase with a parameter")
        }
        return "${applicationName}"
      }.joined())
  }

  // MARK: - Shared pieces

  private static var anyAvailability: [String: Any] {
    ["LNPlatformNameWildcard": ["introducedVersion": "*"]]
  }

  private static func visibility(discoverable: Bool) -> [String: Any] {
    ["assistantOnly": false, "isDiscoverable": discoverable]
  }

  private static func localized(_ key: String) -> [String: Any] {
    ["alternatives": [Any](), "key": key]
  }

  private static func entityValue(_ name: String) -> [String: Any] {
    ["entity": ["wrapper": ["typeName": name]]]
  }

  /// `T` in `<outer><T>`.
  private static func genericArgument(of type: String, _ outer: String) -> String? {
    guard type.hasPrefix(outer + "<"), type.hasSuffix(">") else { return nil }
    return String(type.dropFirst(outer.count + 1).dropLast())
  }

  private func text(
    _ constant: ConstJSON?, _ what: String, of type: ConstType
  ) throws -> [String: Any] {
    guard let literal = constant?.literal else {
      throw unsupported(type, "\(what) that isn't a plain string literal")
    }
    return Self.localized(literal)
  }

  private func flag(_ type: ConstType, _ label: String, default value: Bool) throws -> Bool {
    guard let property = type.staticProperty(label) else { return value }
    guard let flag = property.constant.literal.flatMap(Bool.init) else {
      throw unsupported(type, "'\(label)' that isn't true or false")
    }
    return flag
  }

  private func mangledName(_ type: ConstType) throws -> String {
    guard let name = type.mangledTypeName else {
      throw unsupported(type, "a missing mangled name in the compiler's output")
    }
    return name
  }

  private func requireProtocols(_ type: ConstType, within known: Set<String>) throws {
    let others = type.intentsProtocols.filter { !known.contains($0) }
    guard others.isEmpty else {
      throw unsupported(type, "conformance to \(others.joined(separator: ", "))")
    }
  }

  private func unsupported(_ type: ConstType, _ feature: String) -> AppIntentsMetadata.MetadataError
  {
    .unsupportedDeclaration(type: type.typeName, feature: feature)
  }
}
