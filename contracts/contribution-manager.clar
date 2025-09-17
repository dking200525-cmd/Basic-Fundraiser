;; Basic Fundraiser - Contribution Manager Contract
;; Handle donations and refund logic if goals aren't met
;; Manages contribution processing, escrow, and automatic refunds

;; Error codes
(define-constant ERR-UNAUTHORIZED (err u200))
(define-constant ERR-CAMPAIGN-NOT-FOUND (err u201))
(define-constant ERR-CAMPAIGN-INACTIVE (err u202))
(define-constant ERR-INVALID-AMOUNT (err u203))
(define-constant ERR-CONTRIBUTION-TOO-LOW (err u204))
(define-constant ERR-CONTRIBUTION-TOO-HIGH (err u205))
(define-constant ERR-CAMPAIGN-ENDED (err u206))
(define-constant ERR-ALREADY-REFUNDED (err u207))
(define-constant ERR-REFUND-NOT-AVAILABLE (err u208))
(define-constant ERR-TRANSFER-FAILED (err u209))
(define-constant ERR-CAMPAIGN-SUCCESSFUL (err u210))
(define-constant ERR-INSUFFICIENT-FUNDS (err u211))
(define-constant ERR-WITHDRAWAL-NOT-ALLOWED (err u212))

;; Data variables
(define-data-var contract-owner principal tx-sender)
(define-data-var next-contribution-id uint u1)
(define-data-var total-contributions uint u0)
(define-data-var total-refunds uint u0)
(define-data-var platform-fee-collected uint u0)

;; Contribution tracking
(define-map contributions
    { contribution-id: uint }
    {
        campaign-id: uint,
        contributor: principal,
        amount: uint,
        timestamp: uint,
        refunded: bool,
        refund-amount: uint,
        refund-timestamp: uint,
        anonymous: bool,
        message: (string-ascii 256)
    }
)

;; Campaign contribution totals per user
(define-map user-campaign-contributions
    { user: principal, campaign-id: uint }
    {
        total-contributed: uint,
        contribution-count: uint,
        first-contribution: uint,
        last-contribution: uint,
        refunded: bool
    }
)

;; Campaign funding pool (escrow)
(define-map campaign-funds
    { campaign-id: uint }
    {
        total-collected: uint,
        platform-fees: uint,
        available-for-withdrawal: uint,
        total-refunded: uint,
        withdrawal-count: uint,
        last-withdrawal: uint
    }
)

;; Refund eligibility tracking
(define-map refund-eligibility
    { campaign-id: uint, user: principal }
    {
        eligible-amount: uint,
        claimed: bool,
        claim-deadline: uint,
        processing-fee: uint
    }
)

;; Withdrawal history for successful campaigns
(define-map withdrawal-history
    { campaign-id: uint, withdrawal-id: uint }
    {
        amount: uint,
        recipient: principal,
        timestamp: uint,
        purpose: (string-ascii 128),
        approved-by: principal
    }
)

;; Platform statistics
(define-map platform-metrics
    { metric-type: (string-ascii 32) }
    {
        value: uint,
        last-updated: uint
    }
)

;; Contribution verification and fraud detection
(define-map contribution-verification
    { contribution-id: uint }
    {
        verified: bool,
        risk-score: uint,
        verification-timestamp: uint,
        flagged: bool,
        flag-reason: (string-ascii 128)
    }
)

;; Public Functions

;; Make a contribution to a campaign
(define-public (contribute-to-campaign 
    (campaign-id uint)
    (amount uint)
    (anonymous bool)
    (message (string-ascii 256)))
    (let (
        (contribution-id (var-get next-contribution-id))
        (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
        (platform-fee (/ (* amount u30) u1000)) ;; 3% platform fee
        (net-contribution (- amount platform-fee))
    )
        ;; Validate campaign exists and is active
        (asserts! (is-campaign-active campaign-id) ERR-CAMPAIGN-INACTIVE)
        
        ;; Validate contribution amount
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        (asserts! (>= amount (get-min-contribution campaign-id)) ERR-CONTRIBUTION-TOO-LOW)
        (asserts! (<= amount (get-max-contribution campaign-id)) ERR-CONTRIBUTION-TOO-HIGH)
        
        ;; Check campaign deadline
        (asserts! (< current-time (get-campaign-deadline campaign-id)) ERR-CAMPAIGN-ENDED)
        
        ;; Transfer funds to contract (escrow)
        (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
        
        ;; Record contribution
        (map-set contributions
            { contribution-id: contribution-id }
            {
                campaign-id: campaign-id,
                contributor: tx-sender,
                amount: net-contribution,
                timestamp: current-time,
                refunded: false,
                refund-amount: u0,
                refund-timestamp: u0,
                anonymous: anonymous,
                message: message
            }
        )
        
        ;; Update user campaign contributions
        (update-user-campaign-total tx-sender campaign-id net-contribution contribution-id)
        
        ;; Update campaign funding pool
        (update-campaign-funds campaign-id net-contribution platform-fee)
        
        ;; Update global statistics
        (var-set next-contribution-id (+ contribution-id u1))
        (var-set total-contributions (+ (var-get total-contributions) u1))
        (var-set platform-fee-collected (+ (var-get platform-fee-collected) platform-fee))
        
        ;; Verify contribution (basic fraud detection)
        (unwrap-panic (verify-contribution contribution-id amount))
        
        ;; Update campaign funding status (this would call campaign-creator contract)
        ;; Note: In a real implementation, this would be a cross-contract call
        ;; For this simplified version, we'll track it internally
        
        (ok contribution-id)
    )
)

;; Claim refund for a failed campaign
(define-public (claim-refund (campaign-id uint))
    (let (
        (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
        (refund-info (unwrap! (map-get? refund-eligibility { campaign-id: campaign-id, user: tx-sender }) ERR-REFUND-NOT-AVAILABLE))
        (user-contributions (unwrap! (map-get? user-campaign-contributions { user: tx-sender, campaign-id: campaign-id }) ERR-REFUND-NOT-AVAILABLE))
    )
        ;; Verify campaign failed or was cancelled
        (asserts! (is-campaign-failed-or-cancelled campaign-id) ERR-CAMPAIGN-SUCCESSFUL)
        
        ;; Verify refund not already claimed
        (asserts! (not (get claimed refund-info)) ERR-ALREADY-REFUNDED)
        
        ;; Verify refund deadline hasn't passed
        (asserts! (< current-time (get claim-deadline refund-info)) ERR-REFUND-NOT-AVAILABLE)
        
        ;; Calculate refund amount (minus processing fee)
        (let (
            (refund-amount (- (get eligible-amount refund-info) (get processing-fee refund-info)))
        )
            ;; Transfer refund to user
            (try! (as-contract (stx-transfer? refund-amount tx-sender tx-sender)))
            
            ;; Mark refund as claimed
            (map-set refund-eligibility
                { campaign-id: campaign-id, user: tx-sender }
                (merge refund-info { claimed: true })
            )
            
            ;; Update user campaign contributions as refunded
            (map-set user-campaign-contributions
                { user: tx-sender, campaign-id: campaign-id }
                (merge user-contributions { refunded: true })
            )
            
            ;; Update global refund statistics
            (var-set total-refunds (+ (var-get total-refunds) u1))
            
            ;; Update campaign funds
            (update-campaign-refund campaign-id refund-amount)
            
            (ok refund-amount)
        )
    )
)

;; Withdraw funds from successful campaign (creator only)
(define-public (withdraw-funds 
    (campaign-id uint)
    (amount uint)
    (purpose (string-ascii 128)))
    (let (
        (campaign-funds-info (unwrap! (map-get? campaign-funds { campaign-id: campaign-id }) ERR-CAMPAIGN-NOT-FOUND))
        (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
        (withdrawal-id (+ (get withdrawal-count campaign-funds-info) u1))
    )
        ;; Verify campaign was successful
        (asserts! (is-campaign-successful campaign-id) ERR-WITHDRAWAL-NOT-ALLOWED)
        
        ;; Verify caller is campaign creator
        (asserts! (is-campaign-creator tx-sender campaign-id) ERR-UNAUTHORIZED)
        
        ;; Verify sufficient funds available
        (asserts! (<= amount (get available-for-withdrawal campaign-funds-info)) ERR-INSUFFICIENT-FUNDS)
        
        ;; Transfer funds to creator
        (try! (as-contract (stx-transfer? amount tx-sender tx-sender)))
        
        ;; Record withdrawal
        (map-set withdrawal-history
            { campaign-id: campaign-id, withdrawal-id: withdrawal-id }
            {
                amount: amount,
                recipient: tx-sender,
                timestamp: current-time,
                purpose: purpose,
                approved-by: tx-sender
            }
        )
        
        ;; Update campaign funds
        (map-set campaign-funds
            { campaign-id: campaign-id }
            (merge campaign-funds-info {
                available-for-withdrawal: (- (get available-for-withdrawal campaign-funds-info) amount),
                withdrawal-count: withdrawal-id,
                last-withdrawal: current-time
            })
        )
        
        (ok withdrawal-id)
    )
)

;; Process automatic refunds for failed campaigns (admin only)
(define-public (process-automatic-refunds (campaign-id uint))
    (let (
        (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
        (refund-deadline (+ current-time u86400)) ;; 24 hours to claim
    )
        ;; Only contract owner can process automatic refunds
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-UNAUTHORIZED)
        
        ;; Verify campaign failed
        (asserts! (is-campaign-failed-or-cancelled campaign-id) ERR-CAMPAIGN-SUCCESSFUL)
        
        ;; Set up refund eligibility for all contributors
        ;; This is simplified - in practice, would iterate through all contributors
        (setup-refund-eligibility campaign-id refund-deadline)
        
        (ok true)
    )
)

;; Verify contribution for fraud detection
(define-public (verify-contribution (contribution-id uint) (amount uint))
    (let (
        (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
        (risk-score (calculate-risk-score amount tx-sender))
    )
        ;; Record verification
        (map-set contribution-verification
            { contribution-id: contribution-id }
            {
                verified: (< risk-score u50),
                risk-score: risk-score,
                verification-timestamp: current-time,
                flagged: (>= risk-score u80),
                flag-reason: (if (>= risk-score u80) "High risk transaction" "")
            }
        )
        
        (ok true)
    )
)

;; Emergency pause contributions (admin only)
(define-public (pause-contributions (campaign-id uint))
    (begin
        (asserts! (is-eq tx-sender (var-get contract-owner)) ERR-UNAUTHORIZED)
        ;; In practice, would set a pause flag for the campaign
        (ok true)
    )
)

;; Read-only functions

(define-read-only (get-contribution-info (contribution-id uint))
    (map-get? contributions { contribution-id: contribution-id })
)

(define-read-only (get-user-campaign-contributions (user principal) (campaign-id uint))
    (map-get? user-campaign-contributions { user: user, campaign-id: campaign-id })
)

(define-read-only (get-campaign-funds (campaign-id uint))
    (map-get? campaign-funds { campaign-id: campaign-id })
)

(define-read-only (get-refund-eligibility (campaign-id uint) (user principal))
    (map-get? refund-eligibility { campaign-id: campaign-id, user: user })
)

(define-read-only (get-withdrawal-info (campaign-id uint) (withdrawal-id uint))
    (map-get? withdrawal-history { campaign-id: campaign-id, withdrawal-id: withdrawal-id })
)

(define-read-only (get-contribution-verification (contribution-id uint))
    (map-get? contribution-verification { contribution-id: contribution-id })
)

(define-read-only (get-platform-metrics)
    {
        total-contributions: (var-get total-contributions),
        total-refunds: (var-get total-refunds),
        platform-fee-collected: (var-get platform-fee-collected),
        next-contribution-id: (var-get next-contribution-id)
    }
)

(define-read-only (get-user-total-contributions (user principal))
    ;; Simplified: would aggregate across all campaigns in practice
    u0
)

(define-read-only (is-refund-eligible (campaign-id uint) (user principal))
    (match (map-get? refund-eligibility { campaign-id: campaign-id, user: user })
        eligibility (and (not (get claimed eligibility))
                        (< (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))) (get claim-deadline eligibility)))
        false
    )
)

;; Private functions

(define-private (update-user-campaign-total (user principal) (campaign-id uint) (amount uint) (contribution-id uint))
    (let (
        (existing (default-to 
            { total-contributed: u0, contribution-count: u0, first-contribution: u0, last-contribution: u0, refunded: false }
            (map-get? user-campaign-contributions { user: user, campaign-id: campaign-id })))
        (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
        (map-set user-campaign-contributions
            { user: user, campaign-id: campaign-id }
            {
                total-contributed: (+ (get total-contributed existing) amount),
                contribution-count: (+ (get contribution-count existing) u1),
                first-contribution: (if (is-eq (get contribution-count existing) u0) contribution-id (get first-contribution existing)),
                last-contribution: contribution-id,
                refunded: false
            }
        )
    )
)

(define-private (update-campaign-funds (campaign-id uint) (contribution-amount uint) (platform-fee uint))
    (let (
        (existing (default-to 
            { total-collected: u0, platform-fees: u0, available-for-withdrawal: u0, total-refunded: u0, withdrawal-count: u0, last-withdrawal: u0 }
            (map-get? campaign-funds { campaign-id: campaign-id })))
    )
        (map-set campaign-funds
            { campaign-id: campaign-id }
            {
                total-collected: (+ (get total-collected existing) contribution-amount),
                platform-fees: (+ (get platform-fees existing) platform-fee),
                available-for-withdrawal: (+ (get available-for-withdrawal existing) contribution-amount),
                total-refunded: (get total-refunded existing),
                withdrawal-count: (get withdrawal-count existing),
                last-withdrawal: (get last-withdrawal existing)
            }
        )
    )
)

(define-private (update-campaign-refund (campaign-id uint) (refund-amount uint))
    (let (
        (existing (unwrap-panic (map-get? campaign-funds { campaign-id: campaign-id })))
    )
        (map-set campaign-funds
            { campaign-id: campaign-id }
            (merge existing {
                total-refunded: (+ (get total-refunded existing) refund-amount),
                available-for-withdrawal: (- (get available-for-withdrawal existing) refund-amount)
            })
        )
    )
)

(define-private (setup-refund-eligibility (campaign-id uint) (deadline uint))
    ;; Simplified implementation - in practice would iterate through contributors
    ;; This is a placeholder for the refund setup logic
    true
)

(define-private (calculate-risk-score (amount uint) (user principal))
    ;; Simplified risk scoring - in practice would be more sophisticated
    (if (> amount u100000000) u60 u20) ;; Higher risk for large amounts
)

;; Helper functions to check campaign status (simplified - would query campaign-creator contract)
(define-private (is-campaign-active (campaign-id uint))
    ;; Placeholder: would check campaign-creator contract
    true
)

(define-private (is-campaign-failed-or-cancelled (campaign-id uint))
    ;; Placeholder: would check campaign-creator contract
    false
)

(define-private (is-campaign-successful (campaign-id uint))
    ;; Placeholder: would check campaign-creator contract
    true
)

(define-private (is-campaign-creator (user principal) (campaign-id uint))
    ;; Placeholder: would check campaign-creator contract
    (is-eq user tx-sender)
)

(define-private (get-campaign-deadline (campaign-id uint))
    ;; Placeholder: would query campaign-creator contract
    (+ (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))) u86400)
)

(define-private (get-min-contribution (campaign-id uint))
    ;; Placeholder: would query campaign-creator contract
    u1000000 ;; 1 STX minimum
)

(define-private (get-max-contribution (campaign-id uint))
    ;; Placeholder: would query campaign-creator contract
    u1000000000000 ;; 1M STX maximum
)
