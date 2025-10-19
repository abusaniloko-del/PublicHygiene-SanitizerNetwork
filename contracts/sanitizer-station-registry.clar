;; Sanitizer Station Registry Contract
;; Manages the registration and tracking of sanitizer stations across the network

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-station-exists (err u101))
(define-constant err-station-not-found (err u102))
(define-constant err-invalid-coordinates (err u103))
(define-constant err-invalid-capacity (err u104))
(define-constant err-unauthorized (err u105))
(define-constant err-invalid-status (err u106))

;; Station status constants
(define-constant status-active u1)
(define-constant status-maintenance u2)
(define-constant status-offline u3)
(define-constant status-needs-refill u4)

;; Data Variables
(define-data-var station-counter uint u0)
(define-data-var total-active-stations uint u0)
(define-data-var total-maintenance-requests uint u0)

;; Station data structure
(define-map stations
    { station-id: uint }
    {
        owner: principal,
        location-name: (string-ascii 100),
        latitude: int,
        longitude: int,
        capacity: uint,
        current-level: uint,
        status: uint,
        last-refill: uint,
        last-maintenance: uint,
        installation-date: uint,
        total-refills: uint,
        total-usage: uint,
        accessibility-rating: uint,
        is-verified: bool
    }
)

;; Owner-station mapping
(define-map station-owners
    { owner: principal }
    { station-ids: (list 50 uint) }
)

;; Location-based station mapping
(define-map location-stations
    { location-hash: (buff 32) }
    { station-ids: (list 20 uint) }
)

;; Maintenance schedule tracking
(define-map maintenance-schedule
    { station-id: uint }
    {
        next-maintenance: uint,
        maintenance-frequency: uint,
        assigned-technician: (optional principal),
        priority-level: uint
    }
)

;; Refill schedule tracking
(define-map refill-schedule
    { station-id: uint }
    {
        next-refill: uint,
        refill-frequency: uint,
        supplier: (optional principal),
        alert-threshold: uint
    }
)

;; Station activity log
(define-map activity-log
    { station-id: uint, timestamp: uint }
    {
        activity-type: (string-ascii 50),
        performed-by: principal,
        details: (string-ascii 200),
        verification-status: bool
    }
)

;; Read-only functions
(define-read-only (get-station-info (station-id uint))
    (map-get? stations { station-id: station-id })
)

(define-read-only (get-station-count)
    (var-get station-counter)
)

(define-read-only (get-active-station-count)
    (var-get total-active-stations)
)

(define-read-only (get-maintenance-requests-count)
    (var-get total-maintenance-requests)
)

(define-read-only (get-stations-by-owner (owner principal))
    (default-to { station-ids: (list) } (map-get? station-owners { owner: owner }))
)

(define-read-only (get-maintenance-schedule (station-id uint))
    (map-get? maintenance-schedule { station-id: station-id })
)

(define-read-only (get-refill-schedule (station-id uint))
    (map-get? refill-schedule { station-id: station-id })
)

(define-read-only (get-station-status (station-id uint))
    (match (map-get? stations { station-id: station-id })
        station-data (ok (get status station-data))
        (err err-station-not-found)
    )
)

(define-read-only (calculate-distance (lat1 int) (lon1 int) (lat2 int) (lon2 int))
    (let ((lat-diff (- lat2 lat1))
          (lon-diff (- lon2 lon1)))
        (+ (* lat-diff lat-diff) (* lon-diff lon-diff))
    )
)

(define-read-only (is-station-active (station-id uint))
    (match (map-get? stations { station-id: station-id })
        station-data (is-eq (get status station-data) status-active)
        false
    )
)

;; Public functions
(define-public (register-station (location-name (string-ascii 100)) (latitude int) (longitude int) (capacity uint))
        (let ((station-id (+ (var-get station-counter) u1))
          (current-time stacks-block-height))
        
        ;; Validate inputs
        (asserts! (> capacity u0) (err err-invalid-capacity))
        (asserts! (and (>= latitude -90000000) (<= latitude 90000000)) (err err-invalid-coordinates))
        (asserts! (and (>= longitude -180000000) (<= longitude 180000000)) (err err-invalid-coordinates))
        
        ;; Create station entry
        (map-set stations
            { station-id: station-id }
            {
                owner: tx-sender,
                location-name: location-name,
                latitude: latitude,
                longitude: longitude,
                capacity: capacity,
                current-level: capacity,
                status: status-active,
                last-refill: current-time,
                last-maintenance: current-time,
                installation-date: current-time,
                total-refills: u1,
                total-usage: u0,
                accessibility-rating: u5,
                is-verified: false
            }
        )
        
        ;; Update owner mapping
        (let ((current-stations (default-to { station-ids: (list) } 
                                           (map-get? station-owners { owner: tx-sender }))))
            (map-set station-owners
                { owner: tx-sender }
                { station-ids: (unwrap-panic (as-max-len? 
                                            (append (get station-ids current-stations) station-id) 
                                            u50)) }
            )
        )
        
        ;; Initialize maintenance schedule
        (map-set maintenance-schedule
            { station-id: station-id }
            {
                next-maintenance: (+ current-time u2016), ;; ~2 weeks in blocks
                maintenance-frequency: u2016,
                assigned-technician: none,
                priority-level: u3
            }
        )
        
        ;; Initialize refill schedule
        (map-set refill-schedule
            { station-id: station-id }
            {
                next-refill: (+ current-time u1440), ;; ~1 week in blocks
                refill-frequency: u1440,
                supplier: none,
                alert-threshold: (/ capacity u4) ;; Alert at 25% capacity
            }
        )
        
        ;; Update counters
        (var-set station-counter station-id)
        (var-set total-active-stations (+ (var-get total-active-stations) u1))
        
        ;; Log activity
        (map-set activity-log
            { station-id: station-id, timestamp: current-time }
            {
                activity-type: "REGISTRATION",
                performed-by: tx-sender,
                details: location-name,
                verification-status: false
            }
        )
        
        (ok station-id)
    )
)

(define-public (update-station-status (station-id uint) (new-status uint))
    (let ((station-data (unwrap! (map-get? stations { station-id: station-id }) (err err-station-not-found)))
          (current-time stacks-block-height))
        
        ;; Check if caller is station owner or contract owner
        (asserts! (or (is-eq tx-sender (get owner station-data))
                      (is-eq tx-sender contract-owner)) (err err-unauthorized))
        
        ;; Validate status
        (asserts! (and (>= new-status u1) (<= new-status u4)) (err err-invalid-status))
        
        ;; Update active station counter
        (if (is-eq (get status station-data) status-active)
            (if (not (is-eq new-status status-active))
                (var-set total-active-stations (- (var-get total-active-stations) u1))
                true
            )
            (if (is-eq new-status status-active)
                (var-set total-active-stations (+ (var-get total-active-stations) u1))
                true
            )
        )
        
        ;; Update maintenance requests counter
        (if (is-eq new-status status-maintenance)
            (var-set total-maintenance-requests (+ (var-get total-maintenance-requests) u1))
            true
        )
        
        ;; Update station status
        (map-set stations
            { station-id: station-id }
            (merge station-data { status: new-status })
        )
        
        ;; Log activity
        (map-set activity-log
            { station-id: station-id, timestamp: current-time }
            {
                activity-type: "STATUS_UPDATE",
                performed-by: tx-sender,
                details: (if (is-eq new-status status-active) "ACTIVE"
                           (if (is-eq new-status status-maintenance) "MAINTENANCE" 
                             (if (is-eq new-status status-offline) "OFFLINE" "NEEDS_REFILL"))),
                verification-status: true
            }
        )
        
        (ok new-status)
    )
)

(define-public (update-sanitizer-level (station-id uint) (new-level uint))
    (let ((station-data (unwrap! (map-get? stations { station-id: station-id }) (err err-station-not-found)))
          (current-time stacks-block-height))
        
        ;; Check if caller is station owner or contract owner
        (asserts! (or (is-eq tx-sender (get owner station-data))
                      (is-eq tx-sender contract-owner)) (err err-unauthorized))
        
        ;; Validate level
        (asserts! (<= new-level (get capacity station-data)) (err err-invalid-capacity))
        
        ;; Check if refill occurred
        (let ((was-refilled (> new-level (get current-level station-data))))
            
            ;; Update station data
            (map-set stations
                { station-id: station-id }
                (merge station-data {
                    current-level: new-level,
                    last-refill: (if was-refilled current-time (get last-refill station-data)),
                    total-refills: (if was-refilled 
                                     (+ (get total-refills station-data) u1) 
                                     (get total-refills station-data))
                })
            )
            
            ;; Update status based on level
            (let ((refill-info (map-get? refill-schedule { station-id: station-id }))
                  (alert-threshold (match refill-info
                                          schedule-data (get alert-threshold schedule-data)
                                          (/ (get capacity station-data) u4))))
                (begin
                    (if (<= new-level alert-threshold)
                        (unwrap-panic (update-station-status station-id status-needs-refill))
                        (if (and (is-eq (get status station-data) status-needs-refill)
                                 (> new-level alert-threshold))
                            (unwrap-panic (update-station-status station-id status-active))
                            u0
                        )
                    )
                )
            )
            
            ;; Log activity
            (map-set activity-log
                { station-id: station-id, timestamp: current-time }
                {
                    activity-type: (if was-refilled "REFILL" "LEVEL_UPDATE"),
                    performed-by: tx-sender,
                    details: (if was-refilled "Sanitizer refilled" "Level updated"),
                    verification-status: true
                }
            )
            
            (ok new-level)
        )
    )
)

(define-public (schedule-maintenance (station-id uint) (maintenance-time uint) (technician (optional principal)))
    (let ((station-data (unwrap! (map-get? stations { station-id: station-id }) (err err-station-not-found))))
        
        ;; Check if caller is station owner or contract owner
        (asserts! (or (is-eq tx-sender (get owner station-data))
                      (is-eq tx-sender contract-owner)) (err err-unauthorized))
        
        ;; Update maintenance schedule
        (let ((current-schedule (default-to 
                                { next-maintenance: u0, maintenance-frequency: u2016, assigned-technician: none, priority-level: u3 }
                                (map-get? maintenance-schedule { station-id: station-id }))))
            (map-set maintenance-schedule
                { station-id: station-id }
                (merge current-schedule {
                    next-maintenance: maintenance-time,
                    assigned-technician: technician
                })
            )
        )
        
        ;; Log activity
        (map-set activity-log
            { station-id: station-id, timestamp: stacks-block-height }
            {
                activity-type: "MAINTENANCE_SCHEDULED",
                performed-by: tx-sender,
                details: "Maintenance appointment scheduled",
                verification-status: true
            }
        )
        
        (ok maintenance-time)
    )
)

(define-public (verify-station (station-id uint))
    (let ((station-data (unwrap! (map-get? stations { station-id: station-id }) (err err-station-not-found))))
        
        ;; Only contract owner can verify stations
        (asserts! (is-eq tx-sender contract-owner) (err err-owner-only))
        
        ;; Update verification status
        (map-set stations
            { station-id: station-id }
            (merge station-data { is-verified: true })
        )
        
        ;; Log activity
        (map-set activity-log
            { station-id: station-id, timestamp: stacks-block-height }
            {
                activity-type: "VERIFICATION",
                performed-by: tx-sender,
                details: "Station verified by administrator",
                verification-status: true
            }
        )
        
        (ok true)
    )
)

;; Administrative functions
(define-public (transfer-station-ownership (station-id uint) (new-owner principal))
    (let ((station-data (unwrap! (map-get? stations { station-id: station-id }) (err err-station-not-found))))
        
        ;; Check if caller is current owner
        (asserts! (is-eq tx-sender (get owner station-data)) (err err-unauthorized))
        
        ;; Update station ownership
        (map-set stations
            { station-id: station-id }
            (merge station-data { owner: new-owner })
        )
        
        ;; Log activity
        (map-set activity-log
            { station-id: station-id, timestamp: stacks-block-height }
            {
                activity-type: "OWNERSHIP_TRANSFER",
                performed-by: tx-sender,
                details: "Station ownership transferred",
                verification-status: true
            }
        )
        
        (ok new-owner)
    )
)

;; title: sanitizer-station-registry
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

