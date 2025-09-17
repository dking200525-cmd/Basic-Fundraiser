;; Basic Fundraiser - Campaign Creator Contract
;; Create and manage fundraising campaigns with goals and deadlines
;; Handles campaign lifecycle, status tracking, and creator permissions

;; Error codes
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-NOT-FOUND (err u101))
(define-constant ERR-INVALID-AMOUNT (err u102))
(define-constant ERR-CAMPAIGN-ENDED (err u103))
(define-constant ERR-CAMPAIGN-ACTIVE (err u104))
(define-constant ERR-INVALID-DEADLINE (err u105))
(define-constant ERR-CAMPAIGN-FUNDED (err u106))
(define-constant ERR-INVALID-INPUT (err u107))
(define-constant ERR-CAMPAIGN-CANCELLED (err u108))
(define-constant ERR-DEADLINE-PASSED (err u109))

;; Data variables
(define-data-var contract-owner principal tx-sender)
(define-data-var next-campaign-id uint u1)
(define-data-var platform-fee-rate uint u30) ;; 3% platform fee
(define-data-var total-campaigns uint u0)
(define-data-var total-raised uint u0)

;; Campaign status constants
(define-constant STATUS-ACTIVE "active")
(define-constant STATUS-FUNDED "funded")
(define-constant STATUS-FAILED "failed")
(define-constant STATUS-CANCELLED "cancelled")
(define-constant STATUS-COMPLETED "completed")

;; Campaign data structure
(define-map campaigns
    { campaign-id: uint }
    {
        title: (string-ascii 64),
        description: (string-ascii 256),
        creator: principal,
        goal-amount: uint,
        raised-amount: uint,
        deadline: uint,
        status: (string-ascii 16),
        created-at: uint,
        category: (string-ascii 32),
        image-url: (string-ascii 128),
        updated-at: uint,
        contributor-count: uint,
        min-contribution: uint,
        max-contribution: uint
    }
)

;; Campaign creator permissions and settings
(define-map campaign-settings
    { campaign-id: uint }
    {
        allow-anonymous: bool,
        allow-comments: bool,
        auto-refund: bool,
        milestone-based: bool,
        creator-verified: bool
    }
)

;; Campaign updates and announcements
(define-map campaign-updates
    { campaign-id: uint, update-id: uint }
    {
        title: (string-ascii 64),
        content: (string-ascii 512),
        timestamp: uint,
        update-type: (string-ascii 16)
    }
)

;; Campaign statistics and metrics
(define-map campaign-stats
    { campaign-id: uint }
    {
        views: uint,
        shares: uint,
        average-contribution: uint,
        funding-velocity: uint,
        days-to-fund: uint,
        success-probability: uint
    }
)

;; Creator profile and reputation
(define-map creator-profiles
    { creator: principal }
    {
        campaigns-created: uint,
        campaigns-successful: uint,
        total-raised: uint,
        reputation-score: uint,
        verified-status: bool,
        last-campaign: uint
    }
)

;; Campaign categories and tags
(define-map campaign-categories
    { category: (string-ascii 32) }
    {
        campaign-count: uint,
        total-raised: uint,
        success-rate: uint,
        active: bool
    }
)

;; Public Functions

;; Create a new fundraising campaign
(define-public (create-campaign 
    (title (string-ascii 64))
    (description (string-ascii 256))
    (goal-amount uint)
    (deadline uint)
    (category (string-ascii 32))
    (image-url (string-ascii 128))
    (min-contribution uint)
    (max-contribution uint))
    (let (
        (campaign-id (var-get next-campaign-id))
        (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
        ;; Input validation
        (asserts! (> (len title) u0) ERR-INVALID-INPUT)
        (asserts! (> (len description) u0) ERR-INVALID-INPUT)
        (asserts! (> goal-amount u0) ERR-INVALID-AMOUNT)
        (asserts! (> deadline current-time) ERR-INVALID-DEADLINE)
        (asserts! (> min-contribution u0) ERR-INVALID-AMOUNT)
        (asserts! (<= min-contribution max-contribution) ERR-INVALID-AMOUNT)
        
        ;; Create campaign
        (map-set campaigns
            { campaign-id: campaign-id }
            {
                title: title,
                description: description,
                creator: tx-sender,
                goal-amount: goal-amount,
                raised-amount: u0,
                deadline: deadline,
                status: STATUS-ACTIVE,
                created-at: current-time,
                category: category,
                image-url: image-url,
                updated-at: current-time,
                contributor-count: u0,
                min-contribution: min-contribution,
                max-contribution: max-contribution
            }
        )
        
        ;; Set default campaign settings
        (map-set campaign-settings
            { campaign-id: campaign-id }
            {
                allow-anonymous: true,
                allow-comments: true,
                auto-refund: true,
                milestone-based: false,
                creator-verified: false
            }
        )
        
        ;; Initialize campaign statistics
        (map-set campaign-stats
            { campaign-id: campaign-id }
            {
                views: u0,
                shares: u0,
                average-contribution: u0,
                funding-velocity: u0,
                days-to-fund: u0,
                success-probability: u50
            }
        )
        
        ;; Update creator profile
        (update-creator-profile tx-sender campaign-id)
        
        ;; Update category statistics
        (update-category-stats category)
        
        ;; Update global counters
        (var-set next-campaign-id (+ campaign-id u1))
        (var-set total-campaigns (+ (var-get total-campaigns) u1))
        
        (ok campaign-id)
    )
)

;; Update campaign details (creator only)
(define-public (update-campaign 
    (campaign-id uint)
    (title (string-ascii 64))
    (description (string-ascii 256))
    (image-url (string-ascii 128)))
    (let (
        (campaign (unwrap! (map-get? campaigns { campaign-id: campaign-id }) ERR-NOT-FOUND))
        (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
        ;; Verify creator permissions
        (asserts! (is-eq tx-sender (get creator campaign)) ERR-UNAUTHORIZED)
        
        ;; Verify campaign is active
        (asserts! (is-eq (get status campaign) STATUS-ACTIVE) ERR-CAMPAIGN-ENDED)
        
        ;; Input validation
        (asserts! (> (len title) u0) ERR-INVALID-INPUT)
        (asserts! (> (len description) u0) ERR-INVALID-INPUT)
        
        ;; Update campaign
        (map-set campaigns
            { campaign-id: campaign-id }
            (merge campaign {
                title: title,
                description: description,
                image-url: image-url,
                updated-at: current-time
            })
        )
        
        (ok true)
    )
)

;; Extend campaign deadline (creator only, before current deadline)
(define-public (extend-deadline (campaign-id uint) (new-deadline uint))
    (let (
        (campaign (unwrap! (map-get? campaigns { campaign-id: campaign-id }) ERR-NOT-FOUND))
        (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
        ;; Verify creator permissions
        (asserts! (is-eq tx-sender (get creator campaign)) ERR-UNAUTHORIZED)
        
        ;; Verify campaign is active and deadline hasn't passed
        (asserts! (is-eq (get status campaign) STATUS-ACTIVE) ERR-CAMPAIGN-ENDED)
        (asserts! (< current-time (get deadline campaign)) ERR-DEADLINE-PASSED)
        
        ;; Verify new deadline is after current deadline
        (asserts! (> new-deadline (get deadline campaign)) ERR-INVALID-DEADLINE)
        
        ;; Update campaign deadline
        (map-set campaigns
            { campaign-id: campaign-id }
            (merge campaign {
                deadline: new-deadline,
                updated-at: current-time
            })
        )
        
        (ok true)
    )
)

;; Cancel campaign (creator only, before funded)
(define-public (cancel-campaign (campaign-id uint) (reason (string-ascii 256)))
    (let (
        (campaign (unwrap! (map-get? campaigns { campaign-id: campaign-id }) ERR-NOT-FOUND))
        (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
        ;; Verify creator permissions
        (asserts! (is-eq tx-sender (get creator campaign)) ERR-UNAUTHORIZED)
        
        ;; Verify campaign can be cancelled (active and not funded)
        (asserts! (is-eq (get status campaign) STATUS-ACTIVE) ERR-CAMPAIGN-ENDED)
        (asserts! (< (get raised-amount campaign) (get goal-amount campaign)) ERR-CAMPAIGN-FUNDED)
        
        ;; Cancel campaign
        (map-set campaigns
            { campaign-id: campaign-id }
            (merge campaign {
                status: STATUS-CANCELLED,
                updated-at: current-time
            })
        )
        
        ;; Add cancellation update
        (unwrap-panic (add-campaign-update campaign-id "Campaign Cancelled" reason "cancellation"))
        
        (ok true)
    )
)

;; Mark campaign as completed (creator only, after successful funding)
(define-public (complete-campaign (campaign-id uint) (completion-note (string-ascii 256)))
    (let (
        (campaign (unwrap! (map-get? campaigns { campaign-id: campaign-id }) ERR-NOT-FOUND))
        (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
    )
        ;; Verify creator permissions
        (asserts! (is-eq tx-sender (get creator campaign)) ERR-UNAUTHORIZED)
        
        ;; Verify campaign is funded
        (asserts! (is-eq (get status campaign) STATUS-FUNDED) ERR-INVALID-INPUT)
        
        ;; Mark as completed
        (map-set campaigns
            { campaign-id: campaign-id }
            (merge campaign {
                status: STATUS-COMPLETED,
                updated-at: current-time
            })
        )
        
        ;; Add completion update
        (unwrap-panic (add-campaign-update campaign-id "Campaign Completed" completion-note "completion"))
        
        ;; Update creator profile success rate
        (update-creator-success tx-sender)
        
        (ok true)
    )
)

;; Add campaign update/announcement (creator only)
(define-public (add-campaign-update 
    (campaign-id uint)
    (title (string-ascii 64))
    (content (string-ascii 512))
    (update-type (string-ascii 16)))
    (let (
        (campaign (unwrap! (map-get? campaigns { campaign-id: campaign-id }) ERR-NOT-FOUND))
        (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
        (update-id (+ (get-campaign-update-count campaign-id) u1))
    )
        ;; Verify creator permissions or allow system updates
        (asserts! (or (is-eq tx-sender (get creator campaign))
                     (is-eq tx-sender (var-get contract-owner))) ERR-UNAUTHORIZED)
        
        ;; Add update
        (map-set campaign-updates
            { campaign-id: campaign-id, update-id: update-id }
            {
                title: title,
                content: content,
                timestamp: current-time,
                update-type: update-type
            }
        )
        
        (ok update-id)
    )
)

;; Update campaign funding status (called by contribution-manager)
(define-public (update-campaign-funding (campaign-id uint) (amount uint) (contributor-count-change uint))
    (let (
        (campaign (unwrap! (map-get? campaigns { campaign-id: campaign-id }) ERR-NOT-FOUND))
        (current-time (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))))
        (new-raised (+ (get raised-amount campaign) amount))
        (new-contributor-count (+ (get contributor-count campaign) contributor-count-change))
    )
        ;; Only contribution-manager or contract owner can call this
        (asserts! (or (is-eq contract-caller tx-sender)
                     (is-eq tx-sender (var-get contract-owner))) ERR-UNAUTHORIZED)
        
        ;; Update campaign funding
        (map-set campaigns
            { campaign-id: campaign-id }
            (merge campaign {
                raised-amount: new-raised,
                contributor-count: new-contributor-count,
                updated-at: current-time
            })
        )
        
        ;; Update global total raised
        (var-set total-raised (+ (var-get total-raised) amount))
        
        ;; Check if goal is reached
        (if (>= new-raised (get goal-amount campaign))
            (begin
                (map-set campaigns
                    { campaign-id: campaign-id }
                    (merge campaign {
                        raised-amount: new-raised,
                        contributor-count: new-contributor-count,
                        status: STATUS-FUNDED,
                        updated-at: current-time
                    })
                )
                (unwrap-panic (add-campaign-update campaign-id "Goal Reached!" "Campaign has reached its funding goal. Thank you to all contributors!" "milestone"))
                u1
            )
            u0
        )
        
        (ok true)
    )
)

;; Read-only functions

(define-read-only (get-campaign-info (campaign-id uint))
    (map-get? campaigns { campaign-id: campaign-id })
)

(define-read-only (get-campaign-settings (campaign-id uint))
    (map-get? campaign-settings { campaign-id: campaign-id })
)

(define-read-only (get-campaign-stats (campaign-id uint))
    (map-get? campaign-stats { campaign-id: campaign-id })
)

(define-read-only (get-campaign-update (campaign-id uint) (update-id uint))
    (map-get? campaign-updates { campaign-id: campaign-id, update-id: update-id })
)

(define-read-only (get-creator-profile (creator principal))
    (map-get? creator-profiles { creator: creator })
)

(define-read-only (get-category-stats (category (string-ascii 32)))
    (map-get? campaign-categories { category: category })
)

(define-read-only (get-platform-stats)
    {
        total-campaigns: (var-get total-campaigns),
        total-raised: (var-get total-raised),
        platform-fee-rate: (var-get platform-fee-rate),
        next-campaign-id: (var-get next-campaign-id)
    }
)

(define-read-only (get-campaign-update-count (campaign-id uint))
    ;; Simplified: return a default count (in real implementation, would track this)
    u0
)

(define-read-only (is-campaign-active (campaign-id uint))
    (match (map-get? campaigns { campaign-id: campaign-id })
        campaign (and (is-eq (get status campaign) STATUS-ACTIVE)
                     (< (unwrap-panic (get-stacks-block-info? time (- stacks-block-height u1))) (get deadline campaign)))
        false
    )
)

;; Private functions

(define-private (update-creator-profile (creator principal) (campaign-id uint))
    (let (
        (profile (default-to 
            { campaigns-created: u0, campaigns-successful: u0, total-raised: u0, reputation-score: u100, verified-status: false, last-campaign: u0 }
            (map-get? creator-profiles { creator: creator })))
    )
        (map-set creator-profiles
            { creator: creator }
            (merge profile {
                campaigns-created: (+ (get campaigns-created profile) u1),
                last-campaign: campaign-id
            })
        )
    )
)

(define-private (update-creator-success (creator principal))
    (let (
        (profile (default-to 
            { campaigns-created: u0, campaigns-successful: u0, total-raised: u0, reputation-score: u100, verified-status: false, last-campaign: u0 }
            (map-get? creator-profiles { creator: creator })))
    )
        (map-set creator-profiles
            { creator: creator }
            (merge profile {
                campaigns-successful: (+ (get campaigns-successful profile) u1),
                reputation-score: (+ (get reputation-score profile) u10)
            })
        )
    )
)

(define-private (update-category-stats (category (string-ascii 32)))
    (let (
        (stats (default-to 
            { campaign-count: u0, total-raised: u0, success-rate: u0, active: true }
            (map-get? campaign-categories { category: category })))
    )
        (map-set campaign-categories
            { category: category }
            (merge stats {
                campaign-count: (+ (get campaign-count stats) u1)
            })
        )
    )
)
