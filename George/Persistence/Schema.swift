import CoreData

// ============================================================================
//  THE SCHEMA IS ADDITIVE-ONLY ONCE DEPLOYED TO CLOUDKIT PRODUCTION.
//
//  Allowed after deployment:
//    - add a new entity
//    - add a new optional attribute or relationship to an existing entity
//
//  NOT allowed after deployment (CloudKit will refuse, or devices stop syncing):
//    - rename or delete an entity, attribute or relationship
//    - change an attribute's type
//    - change `encrypted:` on an existing attribute (encryption state is frozen
//      at the first production deploy; it can only be chosen for NEW attributes)
//
//  CloudKit also requires: every attribute optional or defaulted, every
//  relationship optional with an inverse, no unique constraints, no Deny
//  delete rule, no ordered relationships. The helpers below enforce these.
//
//  After ANY change here: run the app once in Debug with the launch argument
//  -initCloudKitSchema, then deploy the schema to Production in CloudKit
//  Console BEFORE making a TestFlight or App Store build. See README.
// ============================================================================

enum Schema {
    /// One shared instance, so tests and the app never load two copies of the model.
    static let model: NSManagedObjectModel = build()

    enum EntityName {
        static let patient = "Patient"
        static let entry = "Entry"
        static let measurement = "Measurement"
        static let tag = "Tag"
    }

    private static func build() -> NSManagedObjectModel {
        let patient = entity(EntityName.patient, CDPatient.self)
        let entry = entity(EntityName.entry, CDEntry.self)
        let measurement = entity(EntityName.measurement, CDMeasurement.self)
        let tag = entity(EntityName.tag, CDTag.self)

        // Patient 1 - * Entry
        let patientEntries = toMany("entries", to: entry)
        let entryPatient = toOne("patient", to: patient)
        link(patientEntries, entryPatient)

        // Patient 1 - * Tag  (keeps unused tags inside the patient's object graph,
        // which is what a CKShare of the patient carries in phase 2)
        let patientTags = toMany("tags", to: tag)
        let tagPatient = toOne("patient", to: patient)
        link(patientTags, tagPatient)

        // Entry 1 - * Measurement
        let entryMeasurements = toMany("measurements", to: measurement)
        let measurementEntry = toOne("entry", to: entry)
        link(entryMeasurements, measurementEntry)

        // Measurement * - * Tag  (tags belong to each measurement, not to the entry)
        let measurementTags = toMany("tags", to: tag)
        let tagMeasurements = toMany("measurements", to: measurement)
        link(measurementTags, tagMeasurements)

        patient.properties = [
            attribute("id", .UUIDAttributeType),
            attribute("name", .stringAttributeType, encrypted: true),
            attribute("dateOfBirth", .stringAttributeType, encrypted: true), // "1948-03-09", no time zone
            attribute("createdAt", .dateAttributeType),
            patientEntries, patientTags
        ]

        entry.properties = [
            attribute("id", .UUIDAttributeType),
            attribute("timestamp", .dateAttributeType, encrypted: true),     // absolute instant (UTC)
            attribute("note", .stringAttributeType, encrypted: true),
            attribute("createdAt", .dateAttributeType),
            attribute("modifiedAt", .dateAttributeType),
            attribute("deletedAt", .dateAttributeType),                      // soft delete; never erased
            attribute("createdByName", .stringAttributeType, encrypted: true),
            attribute("createdByUserID", .stringAttributeType),              // CloudKit user record name
            attribute("lastEditedByName", .stringAttributeType, encrypted: true),
            attribute("lastEditedByUserID", .stringAttributeType),
            entryPatient, entryMeasurements
        ]

        measurement.properties = [
            attribute("id", .UUIDAttributeType),
            attribute("kind", .stringAttributeType),                         // MeasurementKind raw value
            attribute("value", .doubleAttributeType, encrypted: true),       // systolic for blood pressure
            attribute("secondaryValue", .doubleAttributeType, encrypted: true), // diastolic for blood pressure
            attribute("createdAt", .dateAttributeType),
            measurementEntry, measurementTags
        ]

        tag.properties = [
            attribute("id", .UUIDAttributeType),
            attribute("name", .stringAttributeType, encrypted: true),
            attribute("isHidden", .booleanAttributeType, defaultValue: false),
            attribute("isPreset", .booleanAttributeType, defaultValue: false),
            attribute("sortOrder", .integer64AttributeType, defaultValue: 0),
            attribute("createdAt", .dateAttributeType),
            tagPatient, tagMeasurements
        ]

        let model = NSManagedObjectModel()
        model.entities = [patient, entry, measurement, tag]
        return model
    }

    // MARK: Helpers

    private static func entity(_ name: String, _ type: NSManagedObject.Type) -> NSEntityDescription {
        let entity = NSEntityDescription()
        entity.name = name
        entity.managedObjectClassName = NSStringFromClass(type)
        return entity
    }

    private static func attribute(_ name: String, _ type: NSAttributeType, encrypted: Bool = false, defaultValue: Any? = nil) -> NSAttributeDescription {
        let attribute = NSAttributeDescription()
        attribute.name = name
        attribute.attributeType = type
        attribute.isOptional = true
        attribute.defaultValue = defaultValue
        attribute.allowsCloudEncryption = encrypted
        return attribute
    }

    private static func toOne(_ name: String, to destination: NSEntityDescription) -> NSRelationshipDescription {
        let relationship = NSRelationshipDescription()
        relationship.name = name
        relationship.destinationEntity = destination
        relationship.isOptional = true
        relationship.minCount = 0
        relationship.maxCount = 1
        relationship.deleteRule = .nullifyDeleteRule
        return relationship
    }

    private static func toMany(_ name: String, to destination: NSEntityDescription) -> NSRelationshipDescription {
        let relationship = NSRelationshipDescription()
        relationship.name = name
        relationship.destinationEntity = destination
        relationship.isOptional = true
        relationship.minCount = 0
        relationship.maxCount = 0
        // Nullify everywhere: deleting one object must never cascade into erasing readings.
        relationship.deleteRule = .nullifyDeleteRule
        return relationship
    }

    private static func link(_ a: NSRelationshipDescription, _ b: NSRelationshipDescription) {
        a.inverseRelationship = b
        b.inverseRelationship = a
    }
}

// MARK: - Managed objects (used only inside the Persistence folder)

@objc(CDPatient)
final class CDPatient: NSManagedObject {
    @NSManaged var id: UUID?
    @NSManaged var name: String?
    @NSManaged var dateOfBirth: String?
    @NSManaged var createdAt: Date?
    @NSManaged var entries: Set<CDEntry>?
    @NSManaged var tags: Set<CDTag>?
}

@objc(CDEntry)
final class CDEntry: NSManagedObject {
    @NSManaged var id: UUID?
    @NSManaged var timestamp: Date?
    @NSManaged var note: String?
    @NSManaged var createdAt: Date?
    @NSManaged var modifiedAt: Date?
    @NSManaged var deletedAt: Date?
    @NSManaged var createdByName: String?
    @NSManaged var createdByUserID: String?
    @NSManaged var lastEditedByName: String?
    @NSManaged var lastEditedByUserID: String?
    @NSManaged var patient: CDPatient?
    @NSManaged var measurements: Set<CDMeasurement>?
}

@objc(CDMeasurement)
final class CDMeasurement: NSManagedObject {
    @NSManaged var id: UUID?
    @NSManaged var kind: String?
    @NSManaged var value: NSNumber?
    @NSManaged var secondaryValue: NSNumber?
    @NSManaged var createdAt: Date?
    @NSManaged var entry: CDEntry?
    @NSManaged var tags: Set<CDTag>?
}

@objc(CDTag)
final class CDTag: NSManagedObject {
    @NSManaged var id: UUID?
    @NSManaged var name: String?
    @NSManaged var isHidden: Bool
    @NSManaged var isPreset: Bool
    @NSManaged var sortOrder: Int64
    @NSManaged var createdAt: Date?
    @NSManaged var patient: CDPatient?
    @NSManaged var measurements: Set<CDMeasurement>?
}
