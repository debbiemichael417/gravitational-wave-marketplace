;; data-authenticity-verifier Smart Contract
;; Ensures the integrity and authenticity of gravitational wave data

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_INVALID_INPUT (err u101))
(define-constant ERR_NOT_FOUND (err u102))
(define-constant ERR_ALREADY_EXISTS (err u103))
(define-constant ERR_INSUFFICIENT_BALANCE (err u104))
(define-constant ERR_CONTRACT_PAUSED (err u105))
(define-constant ERR_VERIFICATION_FAILED (err u106))

;; Data Variables
(define-data-var contract-paused bool false)
(define-data-var total-verifications uint u0)
(define-data-var admin principal tx-sender)
(define-data-var minimum-reviewers uint u3)

;; Data Maps
(define-map data-submissions 
    uint 
    {
        id: uint,
        submitter: principal,
        data-hash: (buff 32),
        metadata-hash: (buff 32),
        observation-id: uint,
        timestamp: uint,
        verification-status: (string-ascii 20),
        peer-reviews: uint,
        reputation-score: uint
    }
)

(define-map peer-reviews
    {submission-id: uint, reviewer: principal}
    {
        reviewer: principal,
        verification-result: bool,
        confidence-score: uint,
        review-notes: (string-ascii 512),
        timestamp: uint
    }
)

(define-map researcher-reputation
    principal
    {
        total-submissions: uint,
        verified-submissions: uint,
        reviews-conducted: uint,
        reputation-score: uint,
        last-activity: uint
    }
)

(define-map data-provenance
    uint
    {
        submission-id: uint,
        origin-observatory: (string-ascii 32),
        processing-pipeline: (string-ascii 128),
        calibration-data: (string-ascii 128),
        environmental-conditions: (string-ascii 256),
        chain-of-custody: (list 10 principal)
    }
)

;; Private Functions
(define-private (is-admin (user principal))
    (is-eq user (var-get admin))
)

(define-private (is-verified-reviewer (user principal))
    (match (map-get? researcher-reputation user)
        reputation 
            (and 
                (> (get reputation-score reputation) u70)
                (> (get reviews-conducted reputation) u5)
            )
        false
    )
)

(define-private (calculate-reputation-score (submissions uint) (verified uint) (reviews uint))
    (if (> submissions u0)
        (let (
            (verification-rate (/ (* verified u100) submissions))
            (review-bonus (min u30 reviews))
        )
            (min u100 (+ verification-rate review-bonus))
        )
        u50
    )
)

(define-private (generate-submission-id)
    (+ (var-get total-verifications) u1)
)

;; Read-Only Functions
(define-read-only (get-contract-info)
    (ok {
        admin: (var-get admin),
        paused: (var-get contract-paused),
        total-verifications: (var-get total-verifications),
        minimum-reviewers: (var-get minimum-reviewers),
        contract-name: "data-authenticity-verifier"
    })
)

(define-read-only (get-data-submission (submission-id uint))
    (match (map-get? data-submissions submission-id)
        submission (ok submission)
        ERR_NOT_FOUND
    )
)

(define-read-only (get-researcher-reputation (researcher principal))
    (match (map-get? researcher-reputation researcher)
        reputation (ok reputation)
        (ok {total-submissions: u0, verified-submissions: u0, reviews-conducted: u0, reputation-score: u50, last-activity: u0})
    )
)

(define-read-only (get-provenance-info (submission-id uint))
    (match (map-get? data-provenance submission-id)
        provenance (ok provenance)
        ERR_NOT_FOUND
    )
)

(define-read-only (get-peer-review (submission-id uint) (reviewer principal))
    (match (map-get? peer-reviews {submission-id: submission-id, reviewer: reviewer})
        review (ok review)
        ERR_NOT_FOUND
    )
)

;; Public Functions
(define-public (initialize (new-admin principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (var-set admin new-admin)
        (var-set contract-paused false)
        (var-set total-verifications u0)
        (var-set minimum-reviewers u3)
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

(define-public (submit-data (data-hash (buff 32)) (metadata-hash (buff 32)) (observation-id uint) (origin-observatory (string-ascii 32)))
    (let (
        (submission-id (generate-submission-id))
        (current-reputation (default-to 
            {total-submissions: u0, verified-submissions: u0, reviews-conducted: u0, reputation-score: u50, last-activity: u0}
            (map-get? researcher-reputation tx-sender)
        ))
    )
        (asserts! (not (var-get contract-paused)) ERR_CONTRACT_PAUSED)
        (asserts! (> observation-id u0) ERR_INVALID_INPUT)
        
        ;; Record data submission
        (map-set data-submissions submission-id {
            id: submission-id,
            submitter: tx-sender,
            data-hash: data-hash,
            metadata-hash: metadata-hash,
            observation-id: observation-id,
            timestamp: block-height,
            verification-status: "pending",
            peer-reviews: u0,
            reputation-score: (get reputation-score current-reputation)
        })
        
        ;; Record provenance information
        (map-set data-provenance submission-id {
            submission-id: submission-id,
            origin-observatory: origin-observatory,
            processing-pipeline: "standard-v2.1",
            calibration-data: "cal-20240916",
            environmental-conditions: "normal-operations",
            chain-of-custody: (list tx-sender)
        })
        
        ;; Update submitter reputation
        (map-set researcher-reputation tx-sender
            (merge current-reputation {
                total-submissions: (+ (get total-submissions current-reputation) u1),
                last-activity: block-height
            }))
        
        (var-set total-verifications (+ (var-get total-verifications) u1))
        
        (ok {
            submission-id: submission-id,
            status: "pending-review",
            required-reviews: (var-get minimum-reviewers),
            timestamp: block-height
        })
    )
)

(define-public (conduct-peer-review (submission-id uint) (verification-result bool) (confidence-score uint) (review-notes (string-ascii 512)))
    (let (
        (submission (unwrap! (map-get? data-submissions submission-id) ERR_NOT_FOUND))
        (reviewer-reputation (default-to 
            {total-submissions: u0, verified-submissions: u0, reviews-conducted: u0, reputation-score: u50, last-activity: u0}
            (map-get? researcher-reputation tx-sender)
        ))
    )
        (asserts! (not (var-get contract-paused)) ERR_CONTRACT_PAUSED)
        (asserts! (not (is-eq tx-sender (get submitter submission))) ERR_UNAUTHORIZED)
        (asserts! (is-verified-reviewer tx-sender) ERR_UNAUTHORIZED)
        (asserts! (and (>= confidence-score u1) (<= confidence-score u100)) ERR_INVALID_INPUT)
        (asserts! (is-eq (get verification-status submission) "pending") ERR_INVALID_INPUT)
        
        ;; Record the peer review
        (map-set peer-reviews {submission-id: submission-id, reviewer: tx-sender} {
            reviewer: tx-sender,
            verification-result: verification-result,
            confidence-score: confidence-score,
            review-notes: review-notes,
            timestamp: block-height
        })
        
        ;; Update submission review count
        (let (
            (new-review-count (+ (get peer-reviews submission) u1))
        )
            (map-set data-submissions submission-id
                (merge submission {peer-reviews: new-review-count}))
            
            ;; If enough reviews, update verification status
            (if (>= new-review-count (var-get minimum-reviewers))
                (map-set data-submissions submission-id
                    (merge submission {
                        peer-reviews: new-review-count,
                        verification-status: (if verification-result "verified" "disputed")
                    }))
                (ok true)
            )
        )
        
        ;; Update reviewer reputation
        (map-set researcher-reputation tx-sender
            (merge reviewer-reputation {
                reviews-conducted: (+ (get reviews-conducted reviewer-reputation) u1),
                last-activity: block-height,
                reputation-score: (calculate-reputation-score 
                    (get total-submissions reviewer-reputation)
                    (get verified-submissions reviewer-reputation)
                    (+ (get reviews-conducted reviewer-reputation) u1)
                )
            }))
        
        (ok {
            submission-id: submission-id,
            review-accepted: true,
            total-reviews: (+ (get peer-reviews submission) u1),
            verification-result: verification-result,
            timestamp: block-height
        })
    )
)

(define-public (finalize-verification (submission-id uint))
    (let (
        (submission (unwrap! (map-get? data-submissions submission-id) ERR_NOT_FOUND))
        (submitter-reputation (default-to 
            {total-submissions: u0, verified-submissions: u0, reviews-conducted: u0, reputation-score: u50, last-activity: u0}
            (map-get? researcher-reputation (get submitter submission))
        ))
    )
        (asserts! (is-admin tx-sender) ERR_UNAUTHORIZED)
        (asserts! (not (var-get contract-paused)) ERR_CONTRACT_PAUSED)
        (asserts! (>= (get peer-reviews submission) (var-get minimum-reviewers)) ERR_INVALID_INPUT)
        
        (let (
            (is-verified (is-eq (get verification-status submission) "verified"))
            (final-status (if is-verified "publication-ready" "rejected"))
        )
            ;; Update final verification status
            (map-set data-submissions submission-id
                (merge submission {verification-status: final-status}))
            
            ;; Update submitter reputation
            (if is-verified
                (map-set researcher-reputation (get submitter submission)
                    (merge submitter-reputation {
                        verified-submissions: (+ (get verified-submissions submitter-reputation) u1),
                        reputation-score: (calculate-reputation-score 
                            (get total-submissions submitter-reputation)
                            (+ (get verified-submissions submitter-reputation) u1)
                            (get reviews-conducted submitter-reputation)
                        )
                    }))
                (ok true)
            )
            
            (ok {
                submission-id: submission-id,
                final-status: final-status,
                verified: is-verified,
                timestamp: block-height
            })
        )
    )
)

(define-public (track-data-provenance (submission-id uint) (processing-step (string-ascii 128)) (responsible-party principal))
    (let (
        (current-provenance (unwrap! (map-get? data-provenance submission-id) ERR_NOT_FOUND))
        (current-custody (get chain-of-custody current-provenance))
    )
        (asserts! (is-admin tx-sender) ERR_UNAUTHORIZED)
        (asserts! (not (var-get contract-paused)) ERR_CONTRACT_PAUSED)
        
        ;; Update provenance with new processing step
        (map-set data-provenance submission-id
            (merge current-provenance {
                processing-pipeline: processing-step,
                chain-of-custody: (unwrap-panic (as-max-len? (append current-custody responsible-party) u10))
            }))
        
        (ok {
            submission-id: submission-id,
            processing-step: processing-step,
            updated-custody-chain: true,
            timestamp: block-height
        })
    )
)

(define-public (implement-reputation-system (researcher principal) (bonus-score uint))
    (let (
        (current-reputation (default-to 
            {total-submissions: u0, verified-submissions: u0, reviews-conducted: u0, reputation-score: u50, last-activity: u0}
            (map-get? researcher-reputation researcher)
        ))
    )
        (asserts! (is-admin tx-sender) ERR_UNAUTHORIZED)
        (asserts! (not (var-get contract-paused)) ERR_CONTRACT_PAUSED)
        (asserts! (<= bonus-score u20) ERR_INVALID_INPUT)
        
        (map-set researcher-reputation researcher
            (merge current-reputation {
                reputation-score: (min u100 (+ (get reputation-score current-reputation) bonus-score))
            }))
        
        (ok {
            researcher: researcher,
            new-reputation-score: (min u100 (+ (get reputation-score current-reputation) bonus-score)),
            timestamp: block-height
        })
    )
)
