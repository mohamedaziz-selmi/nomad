import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

enum ReservationStatus { pending, confirmed, cancelled }

enum TravelPackStatus { draft, published, archived }

enum TripPlanStatus { draft, planned, inProgress, completed, cancelled }

enum ItineraryItemType { transport, accommodation, activity, rest, other }

/// `unpaid`: no online payment started. Every other value is the server's
/// verified Stripe status (see the payments Worker); the app never sets
/// `paid` on its own.
enum PaymentStatus { unpaid, pending, processing, paid, failed, cancelled, refunded, partiallyRefunded }

/// Delivery of the booking confirmation email; set by the mail integration.
enum EmailDeliveryStatus { notSent, queued, sent, failed }

/// State of [TravelDataStore.refresh]; the startup load happens before the first frame.
enum TravelDataLoadState { loading, ready, error }

/// ISO 4217 code used for records saved before currencies were stored.
const defaultCurrencyCode = 'USD';

bool isValidCurrencyCode(String value) => RegExp(r'^[A-Z]{3}$').hasMatch(value);

bool isValidLatitude(double? value) => value == null || (value >= -90 && value <= 90);

bool isValidLongitude(double? value) => value == null || (value >= -180 && value <= 180);

@immutable
class TransportReservation {
  const TransportReservation({
    required this.id,
    required this.passengerName,
    required this.departure,
    required this.arrival,
    required this.departureDate,
    required this.arrivalDate,
    required this.transportType,
    required this.bookingReference,
    required this.totalPrice,
    this.transportId = '',
    this.reservationDate,
    this.confirmationCode = '',
    this.companyName = '',
    this.seatNumber = '',
    this.status = ReservationStatus.confirmed,
    this.tripPlanId,
    this.currency = defaultCurrencyCode,
    this.paymentStatus = PaymentStatus.unpaid,
    this.paymentReference = '',
    this.emailStatus = EmailDeliveryStatus.notSent,
    this.departureLatitude,
    this.departureLongitude,
    this.arrivalLatitude,
    this.arrivalLongitude,
    this.paymentId,
  });

  final String id;
  final String passengerName;
  final String departure;
  final String arrival;
  final DateTime departureDate;
  final DateTime arrivalDate;
  final String transportType;
  final String transportId;
  final String companyName;
  final String seatNumber;
  final String bookingReference;
  final double totalPrice;
  final DateTime? reservationDate;
  final String confirmationCode;
  final ReservationStatus status;
  final String? tripPlanId;
  final String currency;
  final PaymentStatus paymentStatus;

  /// Transaction id from the payment provider; empty until paid.
  final String paymentReference;
  final EmailDeliveryStatus emailStatus;
  final double? departureLatitude;
  final double? departureLongitude;
  final double? arrivalLatitude;
  final double? arrivalLongitude;

  /// The payments server's id for this booking's payment.
  final String? paymentId;

  /// Bookable online: [transportId] names an offer of the payments catalogue.
  bool get hasOffer => transportId.isNotEmpty;

  /// [clearTripPlan] detaches the reservation from its trip.
  TransportReservation copyWith({
    ReservationStatus? status,
    PaymentStatus? paymentStatus,
    String? paymentReference,
    String? paymentId,
    EmailDeliveryStatus? emailStatus,
    bool clearTripPlan = false,
  }) => TransportReservation(
    id: id,
    passengerName: passengerName,
    departure: departure,
    arrival: arrival,
    departureDate: departureDate,
    arrivalDate: arrivalDate,
    transportType: transportType,
    transportId: transportId,
    companyName: companyName,
    seatNumber: seatNumber,
    bookingReference: bookingReference,
    totalPrice: totalPrice,
    reservationDate: reservationDate,
    confirmationCode: confirmationCode,
    status: status ?? this.status,
    tripPlanId: clearTripPlan ? null : tripPlanId,
    currency: currency,
    paymentStatus: paymentStatus ?? this.paymentStatus,
    paymentReference: paymentReference ?? this.paymentReference,
    emailStatus: emailStatus ?? this.emailStatus,
    departureLatitude: departureLatitude,
    departureLongitude: departureLongitude,
    arrivalLatitude: arrivalLatitude,
    arrivalLongitude: arrivalLongitude,
    paymentId: paymentId ?? this.paymentId,
  );
}

@immutable
class AirbnbReservation {
  const AirbnbReservation({
    required this.id,
    required this.propertyName,
    required this.location,
    required this.checkIn,
    required this.checkOut,
    required this.numberOfGuests,
    required this.numberOfRooms,
    required this.pricePerNight,
    required this.bookingReference,
    this.reservationDate,
    this.confirmationCode = '',
    this.hostName = '',
    this.status = ReservationStatus.confirmed,
    this.tripPlanId,
    this.currency = defaultCurrencyCode,
    this.paymentStatus = PaymentStatus.unpaid,
    this.paymentReference = '',
    this.emailStatus = EmailDeliveryStatus.notSent,
    this.latitude,
    this.longitude,
    this.offerId,
    this.paymentId,
    this.photoPath = '',
  });

  final String id;
  final String propertyName;
  final String location;
  final String hostName;
  final DateTime checkIn;
  final DateTime checkOut;
  final int numberOfGuests;
  final int numberOfRooms;
  final double pricePerNight;
  final String bookingReference;
  final DateTime? reservationDate;
  final String confirmationCode;
  final ReservationStatus status;
  final String? tripPlanId;
  final String currency;
  final PaymentStatus paymentStatus;

  /// Transaction id from the payment provider; empty until paid.
  final String paymentReference;
  final EmailDeliveryStatus emailStatus;
  final double? latitude;
  final double? longitude;

  /// The payments catalogue offer this stay was booked from; null for a stay entered by hand.
  final String? offerId;

  /// The payments server's id for this booking's payment.
  final String? paymentId;

  /// A photo the person added (a JPEG kept by [TravelDataStore.keepPhoto]); empty for none.
  final String photoPath;

  int get nights => checkOut.difference(checkIn).inDays;
  double get totalPrice => nights * pricePerNight;

  /// [clearTripPlan] detaches the reservation from its trip.
  AirbnbReservation copyWith({
    ReservationStatus? status,
    PaymentStatus? paymentStatus,
    String? paymentReference,
    String? paymentId,
    EmailDeliveryStatus? emailStatus,
    bool clearTripPlan = false,
  }) => AirbnbReservation(
    id: id,
    propertyName: propertyName,
    location: location,
    hostName: hostName,
    checkIn: checkIn,
    checkOut: checkOut,
    numberOfGuests: numberOfGuests,
    numberOfRooms: numberOfRooms,
    pricePerNight: pricePerNight,
    bookingReference: bookingReference,
    reservationDate: reservationDate,
    confirmationCode: confirmationCode,
    status: status ?? this.status,
    tripPlanId: clearTripPlan ? null : tripPlanId,
    currency: currency,
    paymentStatus: paymentStatus ?? this.paymentStatus,
    paymentReference: paymentReference ?? this.paymentReference,
    emailStatus: emailStatus ?? this.emailStatus,
    latitude: latitude,
    longitude: longitude,
    offerId: offerId,
    paymentId: paymentId ?? this.paymentId,
    photoPath: photoPath,
  );
}

@immutable
class TravelPack {
  const TravelPack({
    required this.id,
    required this.name,
    required this.description,
    required this.destination,
    required this.durationDays,
    required this.basePrice,
    required this.travelStyle,
    this.imageUrl = '',
    this.imageAsset = '',
    this.status = TravelPackStatus.draft,
    this.currency = defaultCurrencyCode,
    this.validFrom,
    this.validUntil,
    this.includesTransport = false,
    this.includesAccommodation = false,
    this.createdAt,
    this.latitude,
    this.longitude,
  });

  final String id;
  final String name;
  final String description;
  final String destination;
  final int durationDays;
  final double basePrice;
  final String travelStyle;
  final String imageUrl;
  final String imageAsset;
  final TravelPackStatus status;
  final String currency;

  /// Bookable window; null on either side means open-ended.
  final DateTime? validFrom;
  final DateTime? validUntil;
  final bool includesTransport;
  final bool includesAccommodation;
  final DateTime? createdAt;

  /// The destination on the map; null until it is placed.
  final double? latitude;
  final double? longitude;

  /// Published and inside its validity window on [day].
  bool isAvailableOn(DateTime day) =>
      status == TravelPackStatus.published &&
      (validFrom == null || !day.isBefore(validFrom!)) &&
      (validUntil == null || !day.isAfter(validUntil!));
}

@immutable
class ItineraryItem {
  const ItineraryItem({
    required this.id,
    required this.title,
    required this.itemType,
    required this.location,
    this.description = '',
    this.scheduledStart,
    this.scheduledEnd,
    this.estimatedCost = 0,
    this.sortOrder = 0,
    this.notes = '',
    this.reservationId,
  });

  final String id;
  final String title;
  final String description;
  final ItineraryItemType itemType;
  final String location;
  final DateTime? scheduledStart;
  final DateTime? scheduledEnd;
  final double estimatedCost;
  final int sortOrder;
  final String notes;
  final String? reservationId;
}

@immutable
class TripPlan {
  const TripPlan({
    required this.id,
    required this.title,
    required this.departureCity,
    required this.destination,
    required this.startDate,
    required this.endDate,
    required this.numberOfTravelers,
    required this.budget,
    this.status = TripPlanStatus.draft,
    this.travelPackId,
    this.items = const [],
    this.currency = defaultCurrencyCode,
    this.createdAt,
    this.paymentStatus = PaymentStatus.unpaid,
    this.paymentReference = '',
    this.paymentId,
    this.destinationLatitude,
    this.destinationLongitude,
    this.photoPath = '',
    this.ownerId,
  });

  /// The account (`NomadSession.userId`) the trip belongs to. Null for trips
  /// created before ownership existed: those are never attributed to anyone.
  final String? ownerId;

  final String id;
  final String title;
  final String departureCity;
  final String destination;
  final DateTime startDate;
  final DateTime endDate;
  final int numberOfTravelers;
  final double budget;
  final TripPlanStatus status;
  final String? travelPackId;
  final List<ItineraryItem> items;
  final String currency;
  final DateTime? createdAt;

  /// One payment for the whole trip when it was customized from a pack.
  final PaymentStatus paymentStatus;
  final String paymentReference;
  final String? paymentId;

  /// The destination on the map; null until it is placed.
  final double? destinationLatitude;
  final double? destinationLongitude;

  /// A photo the person added (a JPEG kept by [TravelDataStore.keepPhoto]); empty for none.
  final String photoPath;

  TripPlan copyWith({
    List<ItineraryItem>? items,
    bool clearTravelPack = false,
    PaymentStatus? paymentStatus,
    String? paymentReference,
    String? paymentId,
  }) => TripPlan(
    id: id,
    title: title,
    departureCity: departureCity,
    destination: destination,
    startDate: startDate,
    endDate: endDate,
    numberOfTravelers: numberOfTravelers,
    budget: budget,
    status: status,
    travelPackId: clearTravelPack ? null : travelPackId,
    items: List.unmodifiable(items ?? this.items),
    currency: currency,
    createdAt: createdAt,
    paymentStatus: paymentStatus ?? this.paymentStatus,
    paymentReference: paymentReference ?? this.paymentReference,
    paymentId: paymentId ?? this.paymentId,
    destinationLatitude: destinationLatitude,
    destinationLongitude: destinationLongitude,
    photoPath: photoPath,
    ownerId: ownerId,
  );

  /// The same trip attributed to [owner].
  TripPlan withOwner(String? owner) => TripPlan(
    id: id,
    title: title,
    departureCity: departureCity,
    destination: destination,
    startDate: startDate,
    endDate: endDate,
    numberOfTravelers: numberOfTravelers,
    budget: budget,
    status: status,
    travelPackId: travelPackId,
    items: items,
    currency: currency,
    createdAt: createdAt,
    paymentStatus: paymentStatus,
    paymentReference: paymentReference,
    paymentId: paymentId,
    destinationLatitude: destinationLatitude,
    destinationLongitude: destinationLongitude,
    photoPath: photoPath,
    ownerId: owner,
  );

  int get durationDays => endDate.difference(startDate).inDays + 1;
  double get estimatedTotalPrice => items.fold(0, (total, item) => total + item.estimatedCost);
}

/// Synchronous in-memory view of booking data, hydrated from SQLite at startup.
class TravelDataStore extends ChangeNotifier {
  TravelDataStore({String? photoDirectory})
    : _database = null,
      _packs = _defaultPacks(),
      _photoDirectory = photoDirectory ?? _temporaryPhotos;

  static String get _temporaryPhotos => p.join(Directory.systemTemp.path, 'nomad_booking_photos');

  TravelDataStore._fromDatabase(this._database, this._photoDirectory) : _packs = {};

  static Map<String, TravelPack> _defaultPacks() => {
    'pack-lisbon': const TravelPack(
      id: 'pack-lisbon',
      name: 'Lisbon city break',
      description: 'A relaxed introduction to Lisbon and its neighbourhoods.',
      destination: 'Lisbon, Portugal',
      durationDays: 4,
      basePrice: 420,
      travelStyle: 'City',
      imageAsset: 'lisbon',
      status: TravelPackStatus.published,
      latitude: 38.7223,
      longitude: -9.1393,
    ),
    'pack-porto': const TravelPack(
      id: 'pack-porto',
      name: 'Porto & the Douro',
      description: 'Explore Porto and spend a day in the Douro Valley.',
      destination: 'Porto, Portugal',
      durationDays: 5,
      basePrice: 560,
      travelStyle: 'Culture',
      imageAsset: 'porto',
      status: TravelPackStatus.published,
      latitude: 41.1579,
      longitude: -8.6291,
    ),
  };

  static Future<TravelDataStore> open(Database database) async {
    await _createTables(database);
    final photos = database.path == inMemoryDatabasePath || !p.isAbsolute(database.path)
        ? _temporaryPhotos
        : p.join(p.dirname(database.path), 'booking_photos');
    final store = TravelDataStore._fromDatabase(database, photos);
    await store._load();
    return store;
  }

  static Future<void> _createTables(DatabaseExecutor database) async {
    await database.execute('''
      CREATE TABLE IF NOT EXISTS bookings_transport_reservations (
        id TEXT PRIMARY KEY, passenger_name TEXT NOT NULL, departure TEXT NOT NULL,
        arrival TEXT NOT NULL, departure_date INTEGER NOT NULL, arrival_date INTEGER NOT NULL,
        transport_type TEXT NOT NULL, transport_id TEXT NOT NULL, company_name TEXT NOT NULL,
        seat_number TEXT NOT NULL, booking_reference TEXT NOT NULL, total_price REAL NOT NULL,
        reservation_date INTEGER, confirmation_code TEXT NOT NULL, status TEXT NOT NULL,
        trip_plan_id TEXT
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS bookings_airbnb_reservations (
        id TEXT PRIMARY KEY, property_name TEXT NOT NULL, location TEXT NOT NULL,
        host_name TEXT NOT NULL, check_in INTEGER NOT NULL, check_out INTEGER NOT NULL,
        number_of_guests INTEGER NOT NULL, number_of_rooms INTEGER NOT NULL,
        price_per_night REAL NOT NULL, booking_reference TEXT NOT NULL,
        reservation_date INTEGER, confirmation_code TEXT NOT NULL, status TEXT NOT NULL,
        trip_plan_id TEXT
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS bookings_trip_plans (
        id TEXT PRIMARY KEY, title TEXT NOT NULL, departure_city TEXT NOT NULL,
        destination TEXT NOT NULL, start_date INTEGER NOT NULL, end_date INTEGER NOT NULL,
        number_of_travelers INTEGER NOT NULL, budget REAL NOT NULL, status TEXT NOT NULL,
        travel_pack_id TEXT
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS bookings_itinerary_items (
        id TEXT PRIMARY KEY, trip_plan_id TEXT NOT NULL, title TEXT NOT NULL,
        description TEXT NOT NULL, item_type TEXT NOT NULL, location TEXT NOT NULL,
        scheduled_start INTEGER, scheduled_end INTEGER, estimated_cost REAL NOT NULL,
        sort_order INTEGER NOT NULL, notes TEXT NOT NULL, reservation_id TEXT
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS bookings_travel_packs (
        id TEXT PRIMARY KEY, name TEXT NOT NULL, description TEXT NOT NULL,
        destination TEXT NOT NULL, duration_days INTEGER NOT NULL, base_price REAL NOT NULL,
        travel_style TEXT NOT NULL, image_url TEXT NOT NULL, image_asset TEXT NOT NULL,
        status TEXT NOT NULL
      )
    ''');
    await database.execute('''
      CREATE TABLE IF NOT EXISTS bookings_store_meta (
        key TEXT PRIMARY KEY, value TEXT NOT NULL
      )
    ''');
    await _addMissingColumns(database);
    await database.execute(
      'CREATE INDEX IF NOT EXISTS bookings_transport_trip ON bookings_transport_reservations(trip_plan_id)',
    );
    await database.execute(
      'CREATE INDEX IF NOT EXISTS bookings_airbnb_trip ON bookings_airbnb_reservations(trip_plan_id)',
    );
    await database.execute(
      'CREATE INDEX IF NOT EXISTS bookings_itinerary_trip ON bookings_itinerary_items(trip_plan_id, sort_order)',
    );
  }

  /// Columns added after the tables were first released. Existing rows take the
  /// defaults, so older databases upgrade in place without losing data.
  static const _addedColumns = <String, Map<String, String>>{
    'bookings_transport_reservations': {
      'currency': "TEXT NOT NULL DEFAULT '$defaultCurrencyCode'",
      'payment_status': "TEXT NOT NULL DEFAULT 'unpaid'",
      'payment_reference': "TEXT NOT NULL DEFAULT ''",
      'email_status': "TEXT NOT NULL DEFAULT 'notSent'",
      'departure_latitude': 'REAL',
      'departure_longitude': 'REAL',
      'arrival_latitude': 'REAL',
      'arrival_longitude': 'REAL',
      'payment_id': 'TEXT',
    },
    'bookings_airbnb_reservations': {
      'currency': "TEXT NOT NULL DEFAULT '$defaultCurrencyCode'",
      'payment_status': "TEXT NOT NULL DEFAULT 'unpaid'",
      'payment_reference': "TEXT NOT NULL DEFAULT ''",
      'email_status': "TEXT NOT NULL DEFAULT 'notSent'",
      'latitude': 'REAL',
      'longitude': 'REAL',
      'offer_id': 'TEXT',
      'payment_id': 'TEXT',
      'photo_path': "TEXT NOT NULL DEFAULT ''",
    },
    'bookings_trip_plans': {
      'currency': "TEXT NOT NULL DEFAULT '$defaultCurrencyCode'",
      'created_at': 'INTEGER',
      'payment_status': "TEXT NOT NULL DEFAULT 'unpaid'",
      'payment_reference': "TEXT NOT NULL DEFAULT ''",
      'payment_id': 'TEXT',
      'destination_latitude': 'REAL',
      'destination_longitude': 'REAL',
      'photo_path': "TEXT NOT NULL DEFAULT ''",
      // Who the trip belongs to; null for trips made before accounts owned trips.
      'owner_id': 'TEXT',
    },
    'bookings_travel_packs': {
      'currency': "TEXT NOT NULL DEFAULT '$defaultCurrencyCode'",
      'valid_from': 'INTEGER',
      'valid_until': 'INTEGER',
      'includes_transport': 'INTEGER NOT NULL DEFAULT 0',
      'includes_accommodation': 'INTEGER NOT NULL DEFAULT 0',
      'created_at': 'INTEGER',
      'latitude': 'REAL',
      'longitude': 'REAL',
    },
  };

  static Future<void> _addMissingColumns(DatabaseExecutor database) async {
    for (final MapEntry(key: table, value: columns) in _addedColumns.entries) {
      final existing = {for (final row in await database.rawQuery('PRAGMA table_info($table)')) row['name']! as String};
      for (final MapEntry(key: column, value: definition) in columns.entries) {
        if (!existing.contains(column)) {
          await database.execute('ALTER TABLE $table ADD COLUMN $column $definition');
        }
      }
    }
  }

  final Database? _database;

  /// Where photos added to trips and stays are kept, next to the database.
  final String _photoDirectory;
  final Map<String, TransportReservation> _transport = {};
  final Map<String, AirbnbReservation> _airbnb = {};
  final Map<String, TripPlan> _trips = {};
  final Map<String, TravelPack> _packs;
  int _nextId = 0;
  Future<void> _pendingWrites = Future<void>.value();
  TravelDataLoadState _loadState = TravelDataLoadState.ready;
  Object? _loadError;

  TravelDataLoadState get loadState => _loadState;
  Object? get loadError => _loadError;

  /// Re-reads every booking table. On failure the previous data stays visible.
  Future<void> refresh() async {
    if (_database == null || _loadState == TravelDataLoadState.loading) return;
    _loadState = TravelDataLoadState.loading;
    _loadError = null;
    notifyListeners();
    try {
      await _pendingWrites;
      await _load();
      _loadState = TravelDataLoadState.ready;
    } catch (error, stackTrace) {
      debugPrint('NOMAD bookings SQLite load failed: $error\n$stackTrace');
      _loadState = TravelDataLoadState.error;
      _loadError = error;
    }
    notifyListeners();
  }

  Future<void> _load() async {
    final db = _database!;
    await db.transaction((txn) async {
      final marker = await txn.query('bookings_store_meta', where: 'key = ?', whereArgs: ['default_packs_seeded']);
      if (marker.isEmpty) {
        final packs = await txn.query('bookings_travel_packs', columns: ['id'], limit: 1);
        if (packs.isEmpty) {
          for (final pack in _defaultPacks().values) {
            await txn.insert('bookings_travel_packs', _packValues(pack));
          }
        }
        await txn.insert('bookings_store_meta', {'key': 'default_packs_seeded', 'value': '1'});
      }
    });

    // Read everything first so a failed read leaves the current data untouched.
    final transport = [for (final row in await db.query('bookings_transport_reservations')) _transportFromRow(row)];
    final airbnb = [for (final row in await db.query('bookings_airbnb_reservations')) _airbnbFromRow(row)];
    final itemsByTrip = <String, List<ItineraryItem>>{};
    for (final row in await db.query('bookings_itinerary_items', orderBy: 'sort_order, id')) {
      itemsByTrip.putIfAbsent(row['trip_plan_id']! as String, () => []).add(_itemFromRow(row));
    }
    final trips = [
      for (final row in await db.query('bookings_trip_plans')) _tripFromRow(row, itemsByTrip[row['id']] ?? const []),
    ];
    final defaults = _defaultPacks();
    for (final pack in defaults.values) {
      await db.update(
        'bookings_travel_packs',
        {'latitude': pack.latitude, 'longitude': pack.longitude},
        where: 'id = ? AND latitude IS NULL AND longitude IS NULL',
        whereArgs: [pack.id],
      );
    }
    final packs = [for (final row in await db.query('bookings_travel_packs')) _packFromRow(row)];

    _transport
      ..clear()
      ..addEntries(transport.map((value) => MapEntry(value.id, value)));
    _airbnb
      ..clear()
      ..addEntries(airbnb.map((value) => MapEntry(value.id, value)));
    _trips
      ..clear()
      ..addEntries(trips.map((value) => MapEntry(value.id, value)));
    _packs
      ..clear()
      ..addEntries(packs.map((value) => MapEntry(value.id, value)));
  }

  static int _time(DateTime value) => value.microsecondsSinceEpoch;
  static DateTime _date(Object? value) => DateTime.fromMicrosecondsSinceEpoch(value! as int);
  static int? _optionalTime(DateTime? value) => value == null ? null : _time(value);
  static DateTime? _optionalDate(Object? value) => value == null ? null : _date(value);
  static double? _optionalDouble(Object? value) => (value as num?)?.toDouble();

  /// Unknown names (written by a newer build) fall back instead of failing the load.
  static T _enum<T extends Enum>(List<T> values, Object? name, T fallback) =>
      values.where((value) => value.name == name).firstOrNull ?? fallback;

  static Map<String, Object?> _transportValues(TransportReservation value) => {
    'id': value.id,
    'passenger_name': value.passengerName,
    'departure': value.departure,
    'arrival': value.arrival,
    'departure_date': _time(value.departureDate),
    'arrival_date': _time(value.arrivalDate),
    'transport_type': value.transportType,
    'transport_id': value.transportId,
    'company_name': value.companyName,
    'seat_number': value.seatNumber,
    'booking_reference': value.bookingReference,
    'total_price': value.totalPrice,
    'reservation_date': value.reservationDate == null ? null : _time(value.reservationDate!),
    'confirmation_code': value.confirmationCode,
    'status': value.status.name,
    'trip_plan_id': value.tripPlanId,
    'currency': value.currency,
    'payment_status': value.paymentStatus.name,
    'payment_reference': value.paymentReference,
    'email_status': value.emailStatus.name,
    'departure_latitude': value.departureLatitude,
    'departure_longitude': value.departureLongitude,
    'arrival_latitude': value.arrivalLatitude,
    'arrival_longitude': value.arrivalLongitude,
    'payment_id': value.paymentId,
  };

  static TransportReservation _transportFromRow(Map<String, Object?> row) => TransportReservation(
    id: row['id']! as String,
    passengerName: row['passenger_name']! as String,
    departure: row['departure']! as String,
    arrival: row['arrival']! as String,
    departureDate: _date(row['departure_date']),
    arrivalDate: _date(row['arrival_date']),
    transportType: row['transport_type']! as String,
    transportId: row['transport_id']! as String,
    companyName: row['company_name']! as String,
    seatNumber: row['seat_number']! as String,
    bookingReference: row['booking_reference']! as String,
    totalPrice: (row['total_price']! as num).toDouble(),
    reservationDate: row['reservation_date'] == null ? null : _date(row['reservation_date']),
    confirmationCode: row['confirmation_code']! as String,
    status: ReservationStatus.values.byName(row['status']! as String),
    tripPlanId: row['trip_plan_id'] as String?,
    currency: row['currency'] as String? ?? defaultCurrencyCode,
    paymentStatus: _enum(PaymentStatus.values, row['payment_status'], PaymentStatus.unpaid),
    paymentReference: row['payment_reference'] as String? ?? '',
    emailStatus: _enum(EmailDeliveryStatus.values, row['email_status'], EmailDeliveryStatus.notSent),
    departureLatitude: _optionalDouble(row['departure_latitude']),
    departureLongitude: _optionalDouble(row['departure_longitude']),
    arrivalLatitude: _optionalDouble(row['arrival_latitude']),
    arrivalLongitude: _optionalDouble(row['arrival_longitude']),
    paymentId: row['payment_id'] as String?,
  );

  static Map<String, Object?> _airbnbValues(AirbnbReservation value) => {
    'id': value.id,
    'property_name': value.propertyName,
    'location': value.location,
    'host_name': value.hostName,
    'check_in': _time(value.checkIn),
    'check_out': _time(value.checkOut),
    'number_of_guests': value.numberOfGuests,
    'number_of_rooms': value.numberOfRooms,
    'price_per_night': value.pricePerNight,
    'booking_reference': value.bookingReference,
    'reservation_date': value.reservationDate == null ? null : _time(value.reservationDate!),
    'confirmation_code': value.confirmationCode,
    'status': value.status.name,
    'trip_plan_id': value.tripPlanId,
    'currency': value.currency,
    'payment_status': value.paymentStatus.name,
    'payment_reference': value.paymentReference,
    'email_status': value.emailStatus.name,
    'latitude': value.latitude,
    'longitude': value.longitude,
    'offer_id': value.offerId,
    'payment_id': value.paymentId,
    'photo_path': value.photoPath,
  };

  static AirbnbReservation _airbnbFromRow(Map<String, Object?> row) => AirbnbReservation(
    id: row['id']! as String,
    propertyName: row['property_name']! as String,
    location: row['location']! as String,
    hostName: row['host_name']! as String,
    checkIn: _date(row['check_in']),
    checkOut: _date(row['check_out']),
    numberOfGuests: row['number_of_guests']! as int,
    numberOfRooms: row['number_of_rooms']! as int,
    pricePerNight: (row['price_per_night']! as num).toDouble(),
    bookingReference: row['booking_reference']! as String,
    reservationDate: row['reservation_date'] == null ? null : _date(row['reservation_date']),
    confirmationCode: row['confirmation_code']! as String,
    status: ReservationStatus.values.byName(row['status']! as String),
    tripPlanId: row['trip_plan_id'] as String?,
    currency: row['currency'] as String? ?? defaultCurrencyCode,
    paymentStatus: _enum(PaymentStatus.values, row['payment_status'], PaymentStatus.unpaid),
    paymentReference: row['payment_reference'] as String? ?? '',
    emailStatus: _enum(EmailDeliveryStatus.values, row['email_status'], EmailDeliveryStatus.notSent),
    latitude: _optionalDouble(row['latitude']),
    longitude: _optionalDouble(row['longitude']),
    offerId: row['offer_id'] as String?,
    paymentId: row['payment_id'] as String?,
    photoPath: row['photo_path'] as String? ?? '',
  );

  static Map<String, Object?> _tripValues(TripPlan value) => {
    'id': value.id,
    'title': value.title,
    'departure_city': value.departureCity,
    'destination': value.destination,
    'start_date': _time(value.startDate),
    'end_date': _time(value.endDate),
    'number_of_travelers': value.numberOfTravelers,
    'budget': value.budget,
    'status': value.status.name,
    'travel_pack_id': value.travelPackId,
    'currency': value.currency,
    'created_at': _optionalTime(value.createdAt),
    'payment_status': value.paymentStatus.name,
    'payment_reference': value.paymentReference,
    'payment_id': value.paymentId,
    'destination_latitude': value.destinationLatitude,
    'destination_longitude': value.destinationLongitude,
    'photo_path': value.photoPath,
    'owner_id': value.ownerId,
  };

  static TripPlan _tripFromRow(Map<String, Object?> row, List<ItineraryItem> items) => TripPlan(
    id: row['id']! as String,
    title: row['title']! as String,
    departureCity: row['departure_city']! as String,
    destination: row['destination']! as String,
    startDate: _date(row['start_date']),
    endDate: _date(row['end_date']),
    numberOfTravelers: row['number_of_travelers']! as int,
    budget: (row['budget']! as num).toDouble(),
    status: TripPlanStatus.values.byName(row['status']! as String),
    travelPackId: row['travel_pack_id'] as String?,
    items: List.unmodifiable(items),
    currency: row['currency'] as String? ?? defaultCurrencyCode,
    createdAt: _optionalDate(row['created_at']),
    paymentStatus: _enum(PaymentStatus.values, row['payment_status'], PaymentStatus.unpaid),
    paymentReference: row['payment_reference'] as String? ?? '',
    paymentId: row['payment_id'] as String?,
    destinationLatitude: _optionalDouble(row['destination_latitude']),
    destinationLongitude: _optionalDouble(row['destination_longitude']),
    photoPath: row['photo_path'] as String? ?? '',
    ownerId: row['owner_id'] as String?,
  );

  static Map<String, Object?> _itemValues(String tripId, ItineraryItem value) => {
    'id': value.id,
    'trip_plan_id': tripId,
    'title': value.title,
    'description': value.description,
    'item_type': value.itemType.name,
    'location': value.location,
    'scheduled_start': value.scheduledStart == null ? null : _time(value.scheduledStart!),
    'scheduled_end': value.scheduledEnd == null ? null : _time(value.scheduledEnd!),
    'estimated_cost': value.estimatedCost,
    'sort_order': value.sortOrder,
    'notes': value.notes,
    'reservation_id': value.reservationId,
  };

  static ItineraryItem _itemFromRow(Map<String, Object?> row) => ItineraryItem(
    id: row['id']! as String,
    title: row['title']! as String,
    description: row['description']! as String,
    itemType: ItineraryItemType.values.byName(row['item_type']! as String),
    location: row['location']! as String,
    scheduledStart: row['scheduled_start'] == null ? null : _date(row['scheduled_start']),
    scheduledEnd: row['scheduled_end'] == null ? null : _date(row['scheduled_end']),
    estimatedCost: (row['estimated_cost']! as num).toDouble(),
    sortOrder: row['sort_order']! as int,
    notes: row['notes']! as String,
    reservationId: row['reservation_id'] as String?,
  );

  static Map<String, Object?> _packValues(TravelPack value) => {
    'id': value.id,
    'name': value.name,
    'description': value.description,
    'destination': value.destination,
    'duration_days': value.durationDays,
    'base_price': value.basePrice,
    'travel_style': value.travelStyle,
    'image_url': value.imageUrl,
    'image_asset': value.imageAsset,
    'status': value.status.name,
    'currency': value.currency,
    'valid_from': _optionalTime(value.validFrom),
    'valid_until': _optionalTime(value.validUntil),
    'includes_transport': value.includesTransport ? 1 : 0,
    'includes_accommodation': value.includesAccommodation ? 1 : 0,
    'created_at': _optionalTime(value.createdAt),
    'latitude': value.latitude,
    'longitude': value.longitude,
  };

  static TravelPack _packFromRow(Map<String, Object?> row) => TravelPack(
    id: row['id']! as String,
    name: row['name']! as String,
    description: row['description']! as String,
    destination: row['destination']! as String,
    durationDays: row['duration_days']! as int,
    basePrice: (row['base_price']! as num).toDouble(),
    travelStyle: row['travel_style']! as String,
    imageUrl: row['image_url']! as String,
    imageAsset: row['image_asset']! as String,
    status: TravelPackStatus.values.byName(row['status']! as String),
    currency: row['currency'] as String? ?? defaultCurrencyCode,
    validFrom: _optionalDate(row['valid_from']),
    validUntil: _optionalDate(row['valid_until']),
    includesTransport: row['includes_transport'] == 1,
    includesAccommodation: row['includes_accommodation'] == 1,
    createdAt: _optionalDate(row['created_at']),
    latitude: _optionalDouble(row['latitude']),
    longitude: _optionalDouble(row['longitude']),
  );

  void _queueWrite(Future<void> Function(Database db) action) {
    final db = _database;
    if (db == null) return;
    _pendingWrites = _pendingWrites.then((_) async {
      try {
        await action(db);
      } catch (error, stackTrace) {
        debugPrint('NOMAD bookings SQLite write failed: $error\n$stackTrace');
      }
    });
  }

  Future<void> flush() => _pendingWrites;

  List<TransportReservation> get transportReservations => List.unmodifiable(_transport.values);
  List<AirbnbReservation> get airbnbReservations => List.unmodifiable(_airbnb.values);

  /// The signed-in account, set by the app. New trips are stamped with it,
  /// and trips owned by another account are hidden. Null (tests, no
  /// accounts): no ownership, every trip is shown as before.
  String? Function()? currentOwner;

  /// Trips this account may see: its own, plus older trips with no owner.
  List<TripPlan> get tripPlans {
    final owner = currentOwner?.call();
    if (owner == null) return List.unmodifiable(_trips.values);
    return List.unmodifiable(_trips.values.where((t) => t.ownerId == null || t.ownerId == owner));
  }

  /// Trips that provably belong to [userId] (never the unowned older ones).
  List<TripPlan> tripsOwnedBy(String userId) => [
    for (final t in _trips.values)
      if (t.ownerId == userId) t,
  ];
  List<TravelPack> get travelPacks => List.unmodifiable(_packs.values);

  String newId(String prefix) => '$prefix-${DateTime.now().microsecondsSinceEpoch}-${_nextId++}';

  double estimatedTotalFor(TripPlan trip) {
    final linkedTransport = _transport.values
        .where((reservation) => reservation.tripPlanId == trip.id && reservation.status != ReservationStatus.cancelled)
        .fold<double>(0, (total, reservation) => total + reservation.totalPrice);
    final linkedStays = _airbnb.values
        .where((reservation) => reservation.tripPlanId == trip.id && reservation.status != ReservationStatus.cancelled)
        .fold<double>(0, (total, reservation) => total + reservation.totalPrice);
    final unbookedItems = trip.items
        .where((item) => item.reservationId == null)
        .fold<double>(0, (total, item) => total + item.estimatedCost);
    return linkedTransport + linkedStays + unbookedItems;
  }

  /// Keeps a photo (JPEG bytes) for a trip or stay; answers its path for `photoPath`.
  /// Save the record with it, or [discardPhoto] it.
  String keepPhoto(List<int> jpeg) {
    final file = File(p.join(_photoDirectory, '${newId('photo')}.jpg'));
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(jpeg, flush: true);
    return file.path;
  }

  /// Removes a kept photo that no trip or stay uses any more.
  void discardPhoto(String path) {
    if (path.isEmpty || !p.isWithin(_photoDirectory, path)) return;
    if (_airbnb.values.any((v) => v.photoPath == path) || _trips.values.any((v) => v.photoPath == path)) return;
    try {
      File(path).deleteSync();
    } on FileSystemException {
      // Already gone.
    }
  }

  void saveTransport(TransportReservation value) {
    _transport[value.id] = value;
    _queueWrite(
      (db) async => db.insert(
        'bookings_transport_reservations',
        _transportValues(value),
        conflictAlgorithm: ConflictAlgorithm.replace,
      ),
    );
    notifyListeners();
  }

  void deleteTransport(String id) {
    if (_transport.remove(id) == null) return;
    _queueWrite((db) async => db.delete('bookings_transport_reservations', where: 'id = ?', whereArgs: [id]));
    notifyListeners();
  }

  void saveAirbnb(AirbnbReservation value) {
    final previous = _airbnb[value.id]?.photoPath;
    _airbnb[value.id] = value;
    if (previous != null && previous != value.photoPath) discardPhoto(previous);
    _queueWrite(
      (db) async =>
          db.insert('bookings_airbnb_reservations', _airbnbValues(value), conflictAlgorithm: ConflictAlgorithm.replace),
    );
    notifyListeners();
  }

  void deleteAirbnb(String id) {
    final removed = _airbnb.remove(id);
    if (removed == null) return;
    discardPhoto(removed.photoPath);
    _queueWrite((db) async => db.delete('bookings_airbnb_reservations', where: 'id = ?', whereArgs: [id]));
    notifyListeners();
  }

  void saveTrip(TripPlan value) {
    final existing = _trips[value.id];
    // An edit keeps the trip's owner; a new trip belongs to whoever is signed in.
    if (value.ownerId == null) {
      final owner = existing != null ? existing.ownerId : currentOwner?.call();
      if (owner != null) value = value.withOwner(owner);
    }
    final previous = existing?.photoPath;
    _trips[value.id] = value;
    if (previous != null && previous != value.photoPath) discardPhoto(previous);
    _queueWrite((db) async {
      await db.transaction((txn) async {
        await txn.insert('bookings_trip_plans', _tripValues(value), conflictAlgorithm: ConflictAlgorithm.replace);
        await txn.delete('bookings_itinerary_items', where: 'trip_plan_id = ?', whereArgs: [value.id]);
        for (final item in value.items) {
          await txn.insert('bookings_itinerary_items', _itemValues(value.id, item));
        }
      });
    });
    notifyListeners();
  }

  void deleteTrip(String id) {
    final removed = _trips.remove(id);
    if (removed == null) return;
    discardPhoto(removed.photoPath);
    for (final entry in _transport.entries.toList()) {
      if (entry.value.tripPlanId == id) _transport[entry.key] = entry.value.copyWith(clearTripPlan: true);
    }
    for (final entry in _airbnb.entries.toList()) {
      if (entry.value.tripPlanId == id) _airbnb[entry.key] = entry.value.copyWith(clearTripPlan: true);
    }
    _queueWrite(
      (db) => db.transaction((txn) async {
        await txn.update(
          'bookings_transport_reservations',
          {'trip_plan_id': null},
          where: 'trip_plan_id = ?',
          whereArgs: [id],
        );
        await txn.update(
          'bookings_airbnb_reservations',
          {'trip_plan_id': null},
          where: 'trip_plan_id = ?',
          whereArgs: [id],
        );
        await txn.delete('bookings_itinerary_items', where: 'trip_plan_id = ?', whereArgs: [id]);
        await txn.delete('bookings_trip_plans', where: 'id = ?', whereArgs: [id]);
      }),
    );
    notifyListeners();
  }

  void savePack(TravelPack value) {
    _packs[value.id] = value;
    _queueWrite(
      (db) async =>
          db.insert('bookings_travel_packs', _packValues(value), conflictAlgorithm: ConflictAlgorithm.replace),
    );
    notifyListeners();
  }

  void deletePack(String id) {
    if (_packs.remove(id) == null) return;
    for (final entry in _trips.entries.toList()) {
      if (entry.value.travelPackId == id) _trips[entry.key] = entry.value.copyWith(clearTravelPack: true);
    }
    _queueWrite(
      (db) => db.transaction((txn) async {
        await txn.update('bookings_trip_plans', {'travel_pack_id': null}, where: 'travel_pack_id = ?', whereArgs: [id]);
        await txn.delete('bookings_travel_packs', where: 'id = ?', whereArgs: [id]);
      }),
    );
    notifyListeners();
  }

  void saveItineraryItem(String tripId, ItineraryItem item) {
    final trip = _trips[tripId];
    if (trip == null) return;
    final items = [...trip.items];
    final index = items.indexWhere((existing) => existing.id == item.id);
    if (index == -1) {
      items.add(item);
    } else {
      items[index] = item;
    }
    _trips[tripId] = trip.copyWith(items: items);
    _queueWrite(
      (db) async => db.insert(
        'bookings_itinerary_items',
        _itemValues(tripId, item),
        conflictAlgorithm: ConflictAlgorithm.replace,
      ),
    );
    notifyListeners();
  }

  void deleteItineraryItem(String tripId, String itemId) {
    final trip = _trips[tripId];
    if (trip == null) return;
    final items = trip.items.where((item) => item.id != itemId).toList();
    if (items.length == trip.items.length) return;
    _trips[tripId] = trip.copyWith(items: items);
    _queueWrite(
      (db) async =>
          db.delete('bookings_itinerary_items', where: 'trip_plan_id = ? AND id = ?', whereArgs: [tripId, itemId]),
    );
    notifyListeners();
  }
}

class TravelDataScope extends InheritedWidget {
  const TravelDataScope({super.key, required this.store, required super.child});

  final TravelDataStore store;

  static TravelDataStore of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<TravelDataScope>();
    assert(scope != null, 'No TravelDataScope found above this context.');
    return scope!.store;
  }

  /// The store, or null outside the app shell (e.g. a screen tested alone).
  static TravelDataStore? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TravelDataScope>()?.store;

  @override
  bool updateShouldNotify(TravelDataScope oldWidget) => store != oldWidget.store;
}
