;; Supply Management Monitor Contract
;; Tracks sanitizer levels, coordinates refills, and ensures consistent availability

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-invalid-station (err u201))
(define-constant err-unauthorized (err u202))
(define-constant err-invalid-amount (err u203))
(define-constant err-supplier-not-found (err u204))
(define-constant err-insufficient-supply (err u205))
(define-constant err-delivery-pending (err u206))
(define-constant err-invalid-threshold (err u207))

;; Supply status constants
(define-constant supply-status-available u1)
(define-constant supply-status-low u2)
(define-constant supply-status-critical u3)
(define-constant supply-status-empty u4)

;; Order status constants
(define-constant order-status-pending u1)
(define-constant order-status-confirmed u2)
(define-constant order-status-shipped u3)
(define-constant order-status-delivered u4)
(define-constant order-status-cancelled u5)

;; Priority levels
(define-constant priority-low u1)
(define-constant priority-medium u2)
(define-constant priority-high u3)
(define-constant priority-emergency u4)

;; Data Variables
(define-data-var supply-order-counter uint u0)
(define-data-var total-suppliers uint u0)
(define-data-var total-deliveries uint u0)
(define-data-var emergency-threshold uint u10) ;; 10% capacity
(define-data-var critical-threshold uint u25) ;; 25% capacity
(define-data-var low-threshold uint u50) ;; 50% capacity

;; Supply inventory tracking
(define-map supply-inventory
    { station-id: uint }
    {
        current-level: uint,
        capacity: uint,
        last-refill-amount: uint,
        last-refill-date: uint,
        consumption-rate: uint,
        predicted-empty-date: uint,
        alert-level: uint,
        auto-refill-enabled: bool
    }
)

;; Supplier registry
(define-map suppliers
    { supplier-id: uint }
    {
        supplier-address: principal,
        company-name: (string-ascii 100),
        contact-info: (string-ascii 200),
        supply-capacity: uint,
        delivery-radius: uint,
        rating: uint,
        total-deliveries: uint,
        is-active: bool,
        registration-date: uint
    }
)

;; Supply orders tracking
(define-map supply-orders
    { order-id: uint }
    {
        station-id: uint,
        supplier-id: uint,
        requester: principal,
        order-amount: uint,
        order-date: uint,
        requested-delivery-date: uint,
        actual-delivery-date: uint,
        order-status: uint,
        priority-level: uint,
        total-cost: uint,
        delivery-confirmation: bool
    }
)

;; Station-supplier assignments
(define-map station-suppliers
    { station-id: uint }
    {
        primary-supplier: uint,
        backup-suppliers: (list 5 uint),
        preferred-delivery-window: uint,
        special-requirements: (string-ascii 200)
    }
)

;; Delivery tracking
(define-map deliveries
    { delivery-id: uint }
    {
        order-id: uint,
        delivery-person: (optional principal),
        departure-time: uint,
        arrival-time: uint,
        delivery-status: uint,
        delivery-notes: (string-ascii 300),
        confirmation-signature: (optional (buff 64))
    }
)

;; Supply analytics
(define-map supply-analytics
    { station-id: uint, date: uint }
    {
        usage-amount: uint,
        refill-amount: uint,
        downtime-minutes: uint,
        alert-count: uint,
        efficiency-score: uint
    }
)

;; Emergency alerts
(define-map emergency-alerts
    { alert-id: uint }
    {
        station-id: uint,
        alert-type: (string-ascii 50),
        alert-message: (string-ascii 200),
        created-date: uint,
        severity-level: uint,
        resolved-date: (optional uint),
        resolved-by: (optional principal)
    }
)

;; Read-only functions
(define-read-only (get-supply-info (station-id uint))
    (map-get? supply-inventory { station-id: station-id })
)

(define-read-only (get-supplier-info (supplier-id uint))
    (map-get? suppliers { supplier-id: supplier-id })
)

(define-read-only (get-order-info (order-id uint))
    (map-get? supply-orders { order-id: order-id })
)

(define-read-only (get-station-suppliers (station-id uint))
    (map-get? station-suppliers { station-id: station-id })
)

(define-read-only (get-total-suppliers)
    (var-get total-suppliers)
)

(define-read-only (get-total-deliveries)
    (var-get total-deliveries)
)

(define-read-only (calculate-supply-status (station-id uint))
    (match (map-get? supply-inventory { station-id: station-id })
        supply-data
        (let ((percentage (/ (* (get current-level supply-data) u100) (get capacity supply-data))))
            (if (<= percentage (var-get emergency-threshold))
                supply-status-empty
                (if (<= percentage (var-get critical-threshold))
                    supply-status-critical
                    (if (<= percentage (var-get low-threshold))
                        supply-status-low
                        supply-status-available
                    )
                )
            )
        )
        u0
    )
)

(define-read-only (predict-empty-date (station-id uint))
    (match (map-get? supply-inventory { station-id: station-id })
        supply-data
        (if (> (get consumption-rate supply-data) u0)
            (+ stacks-block-height
               (/ (get current-level supply-data) (get consumption-rate supply-data)))
            u0
        )
        u0
    )
)

(define-read-only (get-emergency-alerts-count)
    u10 ;; Simplified for now
)

;; Simplified alert resolution check
(define-read-only (is-alert-resolved (alert-id uint))
    (match (map-get? emergency-alerts { alert-id: alert-id })
        alert-data (is-some (get resolved-date alert-data))
        false
    )
)

(define-read-only (get-alert-info (alert-id uint))
    (map-get? emergency-alerts { alert-id: alert-id })
)

;; Public functions
(define-public (register-supplier (company-name (string-ascii 100)) (contact-info (string-ascii 200)) 
                                  (supply-capacity uint) (delivery-radius uint))
    (let ((supplier-id (+ (var-get total-suppliers) u1))
          (current-time stacks-block-height))
        
        ;; Validate inputs
        (asserts! (> supply-capacity u0) (err err-invalid-amount))
        (asserts! (> delivery-radius u0) (err err-invalid-amount))
        
        ;; Register supplier
        (map-set suppliers
            { supplier-id: supplier-id }
            {
                supplier-address: tx-sender,
                company-name: company-name,
                contact-info: contact-info,
                supply-capacity: supply-capacity,
                delivery-radius: delivery-radius,
                rating: u5,
                total-deliveries: u0,
                is-active: true,
                registration-date: current-time
            }
        )
        
        ;; Update counter
        (var-set total-suppliers supplier-id)
        
        (ok supplier-id)
    )
)

(define-public (initialize-station-supply (station-id uint) (capacity uint))
    (begin
        ;; Only contract owner can initialize stations
        (asserts! (is-eq tx-sender contract-owner) (err err-owner-only))
        
        ;; Initialize supply tracking for station
        (map-set supply-inventory
            { station-id: station-id }
            {
                current-level: capacity,
                capacity: capacity,
                last-refill-amount: capacity,
                last-refill-date: stacks-block-height,
                consumption-rate: u0,
                predicted-empty-date: u0,
                alert-level: (var-get low-threshold),
                auto-refill-enabled: true
            }
        )
        
        (ok station-id)
    )
)

(define-public (update-supply-level (station-id uint) (new-level uint) (consumption-amount uint))
    (let ((supply-data (unwrap! (map-get? supply-inventory { station-id: station-id }) (err err-invalid-station)))
          (current-time stacks-block-height))
        
        ;; Validate level
        (asserts! (<= new-level (get capacity supply-data)) (err err-invalid-amount))
        
        ;; Calculate consumption rate
        (let ((time-diff (- current-time (get last-refill-date supply-data)))
              (new-consumption-rate (if (> time-diff u0)
                                      (/ consumption-amount time-diff)
                                      (get consumption-rate supply-data))))
            
            ;; Update supply data
            (map-set supply-inventory
                { station-id: station-id }
                (merge supply-data {
                    current-level: new-level,
                    consumption-rate: new-consumption-rate,
                    predicted-empty-date: (predict-empty-date station-id)
                })
            )
            
            ;; Check if alerts are needed
            (let ((supply-status (calculate-supply-status station-id)))
                (begin
                    (if (or (is-eq supply-status supply-status-critical)
                            (is-eq supply-status supply-status-empty))
                        (unwrap-panic (create-emergency-alert station-id 
                                                              "LOW_SUPPLY" 
                                                              "Critical sanitizer level detected"
                                                              priority-high))
                        u0
                    )
                )
            )
            
            ;; Auto-trigger refill order if enabled
            (let ((current-supply-status (calculate-supply-status station-id)))
                (begin
                    (if (and (get auto-refill-enabled supply-data)
                             (>= current-supply-status supply-status-low))
                        (match (map-get? station-suppliers { station-id: station-id })
                            supplier-info
                            (unwrap-panic (create-supply-order station-id 
                                                               (get primary-supplier supplier-info)
                                                               (- (get capacity supply-data) new-level)
                                                               priority-medium))
                            u0
                        )
                        u0
                    )
                )
            )
            
            (ok new-level)
        )
    )
)

(define-public (create-supply-order (station-id uint) (supplier-id uint) (order-amount uint) (priority uint))
    (let ((order-id (+ (var-get supply-order-counter) u1))
          (current-time stacks-block-height)
          (supplier-data (unwrap! (map-get? suppliers { supplier-id: supplier-id }) (err err-supplier-not-found))))
        
        ;; Validate inputs
        (asserts! (> order-amount u0) (err err-invalid-amount))
        (asserts! (get is-active supplier-data) (err err-supplier-not-found))
        (asserts! (<= order-amount (get supply-capacity supplier-data)) (err err-insufficient-supply))
        
        ;; Create order
        (map-set supply-orders
            { order-id: order-id }
            {
                station-id: station-id,
                supplier-id: supplier-id,
                requester: tx-sender,
                order-amount: order-amount,
                order-date: current-time,
                requested-delivery-date: (+ current-time u144), ;; ~1 day
                actual-delivery-date: u0,
                order-status: order-status-pending,
                priority-level: priority,
                total-cost: (* order-amount u100), ;; Simple pricing
                delivery-confirmation: false
            }
        )
        
        ;; Update counter
        (var-set supply-order-counter order-id)
        
        (ok order-id)
    )
)

(define-public (confirm-order (order-id uint))
    (let ((order-data (unwrap! (map-get? supply-orders { order-id: order-id }) (err err-invalid-station)))
          (supplier-data (unwrap! (map-get? suppliers { supplier-id: (get supplier-id order-data) }) 
                                  (err err-supplier-not-found))))
        
        ;; Only supplier can confirm their orders
        (asserts! (is-eq tx-sender (get supplier-address supplier-data)) (err err-unauthorized))
        
        ;; Update order status
        (map-set supply-orders
            { order-id: order-id }
            (merge order-data { order-status: order-status-confirmed })
        )
        
        (ok order-id)
    )
)

(define-public (confirm-delivery (order-id uint) (delivered-amount uint))
    (let ((order-data (unwrap! (map-get? supply-orders { order-id: order-id }) (err err-invalid-station)))
          (supply-data (unwrap! (map-get? supply-inventory { station-id: (get station-id order-data) }) 
                                (err err-invalid-station)))
          (current-time stacks-block-height))
        
        ;; Only order requester or supplier can confirm delivery
        (let ((supplier-data (unwrap! (map-get? suppliers { supplier-id: (get supplier-id order-data) }) 
                                      (err err-supplier-not-found))))
            (asserts! (or (is-eq tx-sender (get requester order-data))
                          (is-eq tx-sender (get supplier-address supplier-data))) (err err-unauthorized))
        )
        
        ;; Update order status
        (map-set supply-orders
            { order-id: order-id }
            (merge order-data { 
                order-status: order-status-delivered,
                actual-delivery-date: current-time,
                delivery-confirmation: true
            })
        )
        
        ;; Update supply inventory
        (map-set supply-inventory
            { station-id: (get station-id order-data) }
            (merge supply-data {
                current-level: (+ (get current-level supply-data) delivered-amount),
                last-refill-amount: delivered-amount,
                last-refill-date: current-time
            })
        )
        
        ;; Update delivery counter
        (var-set total-deliveries (+ (var-get total-deliveries) u1))
        
        (ok delivered-amount)
    )
)

(define-public (assign-supplier-to-station (station-id uint) (primary-supplier uint) (backup-suppliers (list 5 uint)))
    (begin
        ;; Only contract owner can assign suppliers
        (asserts! (is-eq tx-sender contract-owner) (err err-owner-only))
        
        ;; Validate primary supplier exists
        (asserts! (is-some (map-get? suppliers { supplier-id: primary-supplier })) (err err-supplier-not-found))
        
        ;; Assign suppliers to station
        (map-set station-suppliers
            { station-id: station-id }
            {
                primary-supplier: primary-supplier,
                backup-suppliers: backup-suppliers,
                preferred-delivery-window: u144, ;; Default 1 day
                special-requirements: ""
            }
        )
        
        (ok station-id)
    )
)

(define-public (create-emergency-alert (station-id uint) (alert-type (string-ascii 50)) 
                                       (alert-message (string-ascii 200)) (severity uint))
    (let ((alert-id (+ (get-emergency-alerts-count) u1))
          (current-time stacks-block-height))
        
        ;; Create emergency alert
        (map-set emergency-alerts
            { alert-id: alert-id }
            {
                station-id: station-id,
                alert-type: alert-type,
                alert-message: alert-message,
                created-date: current-time,
                severity-level: severity,
                resolved-date: none,
                resolved-by: none
            }
        )
        
        (ok alert-id)
    )
)

(define-public (resolve-alert (alert-id uint))
    (let ((alert-data (unwrap! (map-get? emergency-alerts { alert-id: alert-id }) (err err-invalid-station))))
        
        ;; Update alert as resolved
        (map-set emergency-alerts
            { alert-id: alert-id }
            (merge alert-data {
                resolved-date: (some stacks-block-height),
                resolved-by: (some tx-sender)
            })
        )
        
        (ok alert-id)
    )
)

;; Administrative functions
(define-public (update-thresholds (emergency uint) (critical uint) (low uint))
    (begin
        ;; Only contract owner can update thresholds
        (asserts! (is-eq tx-sender contract-owner) (err err-owner-only))
        
        ;; Validate thresholds
        (asserts! (and (< emergency critical) (< critical low) (< low u100)) (err err-invalid-threshold))
        
        ;; Update thresholds
        (var-set emergency-threshold emergency)
        (var-set critical-threshold critical)
        (var-set low-threshold low)
        
        (ok true)
    )
)

(define-public (deactivate-supplier (supplier-id uint))
    (let ((supplier-data (unwrap! (map-get? suppliers { supplier-id: supplier-id }) (err err-supplier-not-found))))
        
        ;; Only contract owner can deactivate suppliers
        (asserts! (is-eq tx-sender contract-owner) (err err-owner-only))
        
        ;; Deactivate supplier
        (map-set suppliers
            { supplier-id: supplier-id }
            (merge supplier-data { is-active: false })
        )
        
        (ok supplier-id)
    )
)

;; title: supply-management-monitor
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

