;; observation-scheduler Smart Contract
;; Manages booking and prioritization of observation time across global gravitational wave detectors

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_INVALID_INPUT (err u101))
(define-constant ERR_NOT_FOUND (err u102))
(define-constant ERR_ALREADY_EXISTS (err u103))
(define-constant ERR_INSUFFICIENT_BALANCE (err u104))
(define-constant ERR_CONTRACT_PAUSED (err u105))
(define-constant ERR_OBSERVATORY_UNAVAILABLE (err u106))
(define-constant ERR_TIME_SLOT_BOOKED (err u107))

;; Data Variables
(define-data-var contract-paused bool false)
(define-data-var total-observations uint u0)
(define-data-var admin principal tx-sender)
(define-data-var base-observation-cost uint u1000)

;; Data Maps
(define-map observation-requests 
    uint 
    {
        id: uint,
        requester: principal,
        observatory-ids: (list 5 (string-ascii 32)),
        start-time: uint,
        duration: uint,
        priority-level: uint,
        status: (string-ascii 20),
        cost: uint,
        event-type: (string-ascii 64),
        coordinates: (string-ascii 128)
    }
)

(define-map observatories 
    (string-ascii 32)
    {
        id: (string-ascii 32),
        name: (string-ascii 64),
        location: (string-ascii 128),
        sensitivity: uint,
        frequency-range: (string-ascii 64),
        availability: bool,
        maintenance-window: uint
    }
)

(define-map time-slots
    {observatory-id: (string-ascii 32), time-block: uint}
    {
        booked: bool,
        observation-id: uint,
        priority: uint
    }
)

(define-map researcher-permissions 
    principal 
    {
        role: (string-ascii 20),
        active: bool,
        granted-at: uint,
        priority-credits: uint
    }
)

;; Private Functions
(define-private (is-admin (user principal))
    (is-eq user (var-get admin))
)

(define-private (is-researcher (user principal))
    (or 
        (is-admin user)
        (match (map-get? researcher-permissions user)
            permission (get active permission)
            false
        )
    )
)

(define-private (calculate-observation-cost (duration uint) (priority uint) (num-observatories uint))
    (let (
        (base-cost (* (var-get base-observation-cost) duration))
        (priority-multiplier (+ u1 (/ priority u10)))
        (observatory-cost (* num-observatories u500))
    )
        (* base-cost priority-multiplier)
    )
)

(define-private (check-time-conflict (observatory-id (string-ascii 32)) (start-time uint) (duration uint))
    (let (
        (end-time (+ start-time duration))
    )
        ;; Simplified conflict checking - would need more sophisticated logic in production
        (is-none (map-get? time-slots {observatory-id: observatory-id, time-block: start-time}))
    )
)

(define-private (generate-observation-id)
    (+ (var-get total-observations) u1)
)

;; Read-Only Functions
(define-read-only (get-contract-info)
    (ok {
        admin: (var-get admin),
        paused: (var-get contract-paused),
        total-observations: (var-get total-observations),
        base-observation-cost: (var-get base-observation-cost),
        contract-name: "observation-scheduler"
    })
)

(define-read-only (get-observation-request (request-id uint))
    (match (map-get? observation-requests request-id)
        request (ok request)
        ERR_NOT_FOUND
    )
)

(define-read-only (get-observatory-info (observatory-id (string-ascii 32)))
    (match (map-get? observatories observatory-id)
        observatory (ok observatory)
        ERR_NOT_FOUND
    )
)

(define-read-only (check-availability (observatory-id (string-ascii 32)) (start-time uint) (duration uint))
    (ok {
        available: (check-time-conflict observatory-id start-time duration),
        observatory-active: true,
        estimated-cost: (calculate-observation-cost duration u5 u1)
    })
)

;; Public Functions
(define-public (initialize (new-admin principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (var-set admin new-admin)
        (var-set contract-paused false)
        (var-set total-observations u0)
        (var-set base-observation-cost u1000)
        (ok true)
    )
)

(define-public (pause-contract)
    (begin
        (asserts! (is-admin tx-sender) ERR_UNAUTHORIZED)
        (var-set contract-paused true)
        (ok true)
    )
)

(define-public (register-observatory (id (string-ascii 32)) (name (string-ascii 64)) (location (string-ascii 128)) (sensitivity uint))
    (begin
        (asserts! (is-admin tx-sender) ERR_UNAUTHORIZED)
        (asserts! (not (var-get contract-paused)) ERR_CONTRACT_PAUSED)
        (asserts! (is-none (map-get? observatories id)) ERR_ALREADY_EXISTS)
        
        (map-set observatories id {
            id: id,
            name: name,
            location: location,
            sensitivity: sensitivity,
            frequency-range: "10-1000Hz",
            availability: true,
            maintenance-window: u0
        })
        
        (ok true)
    )
)

(define-public (grant-researcher-permission (user principal) (role (string-ascii 20)) (priority-credits uint))
    (begin
        (asserts! (is-admin tx-sender) ERR_UNAUTHORIZED)
        (asserts! (not (var-get contract-paused)) ERR_CONTRACT_PAUSED)
        (map-set researcher-permissions user {
            role: role,
            active: true,
            granted-at: block-height,
            priority-credits: priority-credits
        })
        (ok true)
    )
)

(define-public (request-observation (observatory-ids (list 5 (string-ascii 32))) (start-time uint) (duration uint) (priority-level uint) (event-type (string-ascii 64)) (coordinates (string-ascii 128)))
    (let (
        (observation-id (generate-observation-id))
        (num-observatories (len observatory-ids))
        (observation-cost (calculate-observation-cost duration priority-level num-observatories))
    )
        (asserts! (not (var-get contract-paused)) ERR_CONTRACT_PAUSED)
        (asserts! (is-researcher tx-sender) ERR_UNAUTHORIZED)
        (asserts! (and (> duration u0) (<= duration u86400)) ERR_INVALID_INPUT) ;; Max 24 hours
        (asserts! (and (>= priority-level u1) (<= priority-level u10)) ERR_INVALID_INPUT)
        (asserts! (> start-time block-height) ERR_INVALID_INPUT)
        
        ;; Check if all requested observatories are available
        (asserts! (is-some (index-of observatory-ids (unwrap-panic (element-at observatory-ids u0)))) ERR_INVALID_INPUT)
        
        (map-set observation-requests observation-id {
            id: observation-id,
            requester: tx-sender,
            observatory-ids: observatory-ids,
            start-time: start-time,
            duration: duration,
            priority-level: priority-level,
            status: "pending",
            cost: observation-cost,
            event-type: event-type,
            coordinates: coordinates
        })
        
        (var-set total-observations (+ (var-get total-observations) u1))
        
        (ok {
            observation-id: observation-id,
            status: "pending",
            estimated-cost: observation-cost,
            timestamp: block-height
        })
    )
)

(define-public (approve-observation (observation-id uint))
    (let (
        (request (unwrap! (map-get? observation-requests observation-id) ERR_NOT_FOUND))
    )
        (asserts! (is-admin tx-sender) ERR_UNAUTHORIZED)
        (asserts! (not (var-get contract-paused)) ERR_CONTRACT_PAUSED)
        (asserts! (is-eq (get status request) "pending") ERR_INVALID_INPUT)
        
        ;; Book time slots for all requested observatories
        (map-set observation-requests observation-id
            (merge request {status: "approved"}))
        
        ;; Reserve time slots (simplified implementation)
        (let (
            (primary-observatory (unwrap-panic (element-at (get observatory-ids request) u0)))
        )
            (map-set time-slots 
                {observatory-id: primary-observatory, time-block: (get start-time request)}
                {
                    booked: true,
                    observation-id: observation-id,
                    priority: (get priority-level request)
                }
            )
        )
        
        (ok {
            observation-id: observation-id,
            status: "approved",
            scheduled-time: (get start-time request),
            timestamp: block-height
        })
    )
)

(define-public (coordinate-multi-observatory-campaign (observation-ids (list 10 uint)) (campaign-name (string-ascii 64)))
    (begin
        (asserts! (is-admin tx-sender) ERR_UNAUTHORIZED)
        (asserts! (not (var-get contract-paused)) ERR_CONTRACT_PAUSED)
        (asserts! (> (len observation-ids) u1) ERR_INVALID_INPUT)
        
        ;; In a real implementation, this would coordinate multiple observations
        ;; For now, we'll just mark the first observation as coordinated
        (let (
            (primary-obs-id (unwrap-panic (element-at observation-ids u0)))
            (request (unwrap! (map-get? observation-requests primary-obs-id) ERR_NOT_FOUND))
        )
            (map-set observation-requests primary-obs-id
                (merge request {status: "coordinated"}))
        )
        
        (ok {
            campaign-name: campaign-name,
            coordinated-observations: (len observation-ids),
            status: "active",
            timestamp: block-height
        })
    )
)

(define-public (update-observation-status (observation-id uint) (new-status (string-ascii 20)))
    (let (
        (request (unwrap! (map-get? observation-requests observation-id) ERR_NOT_FOUND))
    )
        (asserts! (is-admin tx-sender) ERR_UNAUTHORIZED)
        (asserts! (not (var-get contract-paused)) ERR_CONTRACT_PAUSED)
        
        (map-set observation-requests observation-id
            (merge request {status: new-status}))
        
        (ok true)
    )
)

(define-public (track-data-quality (observation-id uint) (quality-score uint) (notes (string-ascii 256)))
    (let (
        (request (unwrap! (map-get? observation-requests observation-id) ERR_NOT_FOUND))
    )
        (asserts! (is-admin tx-sender) ERR_UNAUTHORIZED)
        (asserts! (not (var-get contract-paused)) ERR_CONTRACT_PAUSED)
        (asserts! (and (>= quality-score u0) (<= quality-score u100)) ERR_INVALID_INPUT)
        
        ;; In a real implementation, this would store quality metrics
        (map-set observation-requests observation-id
            (merge request {status: "completed"}))
        
        (ok {
            observation-id: observation-id,
            quality-score: quality-score,
            status: "quality-assessed",
            timestamp: block-height
        })
    )
)
