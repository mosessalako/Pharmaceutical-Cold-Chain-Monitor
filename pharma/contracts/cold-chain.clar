;; Pharmaceutical Cold Chain Monitor Smart Contract
;; Tracks temperature-sensitive pharmaceutical shipments with robust monitoring

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-temp (err u103))
(define-constant err-already-exists (err u104))
(define-constant err-shipment-completed (err u105))
(define-constant err-invalid-status (err u106))
(define-constant err-breach-exists (err u107))
(define-constant err-invalid-input (err u108))

;; Data Variables
(define-data-var shipment-nonce uint u0)
(define-data-var reading-nonce uint u0)

;; Shipment status types
(define-constant status-created u1)
(define-constant status-in-transit u2)
(define-constant status-delivered u3)
(define-constant status-breached u4)
(define-constant status-quarantined u5)

;; Data Maps
(define-map shipments
  { shipment-id: uint }
  {
    drug-name: (string-ascii 100),
    origin: (string-ascii 100),
    destination: (string-ascii 100),
    carrier: principal,
    min-temp: int,
    max-temp: int,
    status: uint,
    created-at: uint,
    delivered-at: (optional uint),
    breach-count: uint,
    owner: principal
  }
)

(define-map temperature-readings
  { reading-id: uint }
  {
    shipment-id: uint,
    temperature: int,
    humidity: uint,
    location: (string-ascii 100),
    recorded-by: principal,
    timestamp: uint
  }
)

(define-map temperature-breaches
  { breach-id: uint }
  {
    shipment-id: uint,
    temperature: int,
    breach-type: (string-ascii 20),
    severity: uint,
    timestamp: uint,
    resolved: bool
  }
)

(define-map authorized-carriers principal bool)
(define-map authorized-monitors principal bool)
(define-map shipment-breach-ids { shipment-id: uint } (list 50 uint))

;; Validation Functions
(define-private (is-valid-principal (addr principal))
  (not (is-eq addr contract-owner))
)

(define-private (is-valid-string (str (string-ascii 100)))
  (> (len str) u0)
)

(define-private (is-valid-shipment-id (id uint))
  (and (> id u0) (<= id (var-get shipment-nonce)))
)

;; Authorization Functions
(define-public (add-authorized-carrier (carrier principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-valid-principal carrier) err-invalid-input)
    (ok (map-set authorized-carriers carrier true))
  )
)

(define-public (add-authorized-monitor (monitor principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-valid-principal monitor) err-invalid-input)
    (ok (map-set authorized-monitors monitor true))
  )
)

(define-public (remove-authorized-carrier (carrier principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-valid-principal carrier) err-invalid-input)
    (ok (map-delete authorized-carriers carrier))
  )
)

;; Shipment Management
(define-public (create-shipment 
  (drug-name (string-ascii 100))
  (origin (string-ascii 100))
  (destination (string-ascii 100))
  (carrier principal)
  (min-temp int)
  (max-temp int))
  (let
    (
      (shipment-id (+ (var-get shipment-nonce) u1))
    )
    (asserts! (is-valid-string drug-name) err-invalid-input)
    (asserts! (is-valid-string origin) err-invalid-input)
    (asserts! (is-valid-string destination) err-invalid-input)
    (asserts! (< min-temp max-temp) err-invalid-temp)
    (asserts! (default-to false (map-get? authorized-carriers carrier)) err-unauthorized)
    (map-set shipments
      { shipment-id: shipment-id }
      {
        drug-name: drug-name,
        origin: origin,
        destination: destination,
        carrier: carrier,
        min-temp: min-temp,
        max-temp: max-temp,
        status: status-created,
        created-at: block-height,
        delivered-at: none,
        breach-count: u0,
        owner: tx-sender
      }
    )
    (var-set shipment-nonce shipment-id)
    (ok shipment-id)
  )
)

(define-public (start-shipment (shipment-id uint))
  (let
    (
      (shipment (unwrap! (map-get? shipments { shipment-id: shipment-id }) err-not-found))
    )
    (asserts! (is-valid-shipment-id shipment-id) err-invalid-input)
    (asserts! (or (is-eq tx-sender (get owner shipment)) 
                  (is-eq tx-sender (get carrier shipment))) err-unauthorized)
    (asserts! (is-eq (get status shipment) status-created) err-invalid-status)
    (ok (map-set shipments
      { shipment-id: shipment-id }
      (merge shipment { status: status-in-transit })
    ))
  )
)

(define-public (complete-shipment (shipment-id uint))
  (let
    (
      (shipment (unwrap! (map-get? shipments { shipment-id: shipment-id }) err-not-found))
    )
    (asserts! (is-valid-shipment-id shipment-id) err-invalid-input)
    (asserts! (is-eq tx-sender (get carrier shipment)) err-unauthorized)
    (asserts! (is-eq (get status shipment) status-in-transit) err-invalid-status)
    (ok (map-set shipments
      { shipment-id: shipment-id }
      (merge shipment { 
        status: status-delivered,
        delivered-at: (some block-height)
      })
    ))
  )
)

;; Temperature Monitoring
(define-public (record-temperature
  (shipment-id uint)
  (temperature int)
  (humidity uint)
  (location (string-ascii 100)))
  (let
    (
      (shipment (unwrap! (map-get? shipments { shipment-id: shipment-id }) err-not-found))
      (reading-id (+ (var-get reading-nonce) u1))
      (is-breach (or (< temperature (get min-temp shipment)) 
                     (> temperature (get max-temp shipment))))
    )
    (asserts! (is-valid-shipment-id shipment-id) err-invalid-input)
    (asserts! (is-valid-string location) err-invalid-input)
    (asserts! (<= humidity u100) err-invalid-input)
    (asserts! (default-to false (map-get? authorized-monitors tx-sender)) err-unauthorized)
    (asserts! (is-eq (get status shipment) status-in-transit) err-shipment-completed)
    (map-set temperature-readings
      { reading-id: reading-id }
      {
        shipment-id: shipment-id,
        temperature: temperature,
        humidity: humidity,
        location: location,
        recorded-by: tx-sender,
        timestamp: block-height
      }
    )
    (var-set reading-nonce reading-id)
    (if is-breach
      (begin
        (try! (record-breach shipment-id temperature))
        (ok reading-id)
      )
      (ok reading-id)
    )
  )
)

(define-private (record-breach (shipment-id uint) (temperature int))
  (let
    (
      (shipment (unwrap! (map-get? shipments { shipment-id: shipment-id }) err-not-found))
      (breach-id (+ (var-get reading-nonce) u1000))
      (breach-type (if (< temperature (get min-temp shipment)) "below-min" "above-max"))
      (temp-diff (if (< temperature (get min-temp shipment))
                    (- (get min-temp shipment) temperature)
                    (- temperature (get max-temp shipment))))
      (severity (if (> temp-diff 5) u3 (if (> temp-diff 2) u2 u1)))
      (new-breach-count (+ (get breach-count shipment) u1))
      (current-breaches (default-to (list) (map-get? shipment-breach-ids { shipment-id: shipment-id })))
    )
    (map-set temperature-breaches
      { breach-id: breach-id }
      {
        shipment-id: shipment-id,
        temperature: temperature,
        breach-type: breach-type,
        severity: severity,
        timestamp: block-height,
        resolved: false
      }
    )
    (map-set shipment-breach-ids
      { shipment-id: shipment-id }
      (unwrap! (as-max-len? (append current-breaches breach-id) u50) err-breach-exists)
    )
    (map-set shipments
      { shipment-id: shipment-id }
      (merge shipment { 
        breach-count: new-breach-count,
        status: (if (>= new-breach-count u3) status-quarantined (get status shipment))
      })
    )
    (ok true)
  )
)

(define-public (quarantine-shipment (shipment-id uint))
  (let
    (
      (shipment (unwrap! (map-get? shipments { shipment-id: shipment-id }) err-not-found))
    )
    (asserts! (is-valid-shipment-id shipment-id) err-invalid-input)
    (asserts! (or (is-eq tx-sender contract-owner) 
                  (is-eq tx-sender (get owner shipment))) err-unauthorized)
    (ok (map-set shipments
      { shipment-id: shipment-id }
      (merge shipment { status: status-quarantined })
    ))
  )
)

;; Read-only Functions
(define-read-only (get-shipment (shipment-id uint))
  (ok (map-get? shipments { shipment-id: shipment-id }))
)

(define-read-only (get-reading (reading-id uint))
  (ok (map-get? temperature-readings { reading-id: reading-id }))
)

(define-read-only (get-breach (breach-id uint))
  (ok (map-get? temperature-breaches { breach-id: breach-id }))
)

(define-read-only (get-shipment-breaches (shipment-id uint))
  (ok (map-get? shipment-breach-ids { shipment-id: shipment-id }))
)

(define-read-only (is-carrier-authorized (carrier principal))
  (ok (default-to false (map-get? authorized-carriers carrier)))
)

(define-read-only (is-monitor-authorized (monitor principal))
  (ok (default-to false (map-get? authorized-monitors monitor)))
)

(define-read-only (get-shipment-status (shipment-id uint))
  (ok (get status (unwrap! (map-get? shipments { shipment-id: shipment-id }) err-not-found)))
)

(define-read-only (get-total-shipments)
  (ok (var-get shipment-nonce))
)

(define-read-only (get-total-readings)
  (ok (var-get reading-nonce))
)

(define-read-only (is-shipment-compliant (shipment-id uint))
  (let
    (
      (shipment (unwrap! (map-get? shipments { shipment-id: shipment-id }) err-not-found))
    )
    (ok (and 
      (< (get breach-count shipment) u3)
      (not (is-eq (get status shipment) status-quarantined))
    ))
  )
)