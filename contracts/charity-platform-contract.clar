;; Charity Platform Contract
;; Transparent charitable giving platform with organization verification and fund tracking

;; Constants
(define-constant ERR-NOT-AUTHORIZED (err u8001))
(define-constant ERR-NOT-FOUND (err u8002))
(define-constant ERR-ALREADY-EXISTS (err u8003))
(define-constant ERR-INVALID-AMOUNT (err u8004))
(define-constant ERR-CAMPAIGN-ENDED (err u8005))
(define-constant ERR-GOAL-NOT-REACHED (err u8006))
(define-constant ERR-INSUFFICIENT-FUNDS (err u8007))
(define-constant ERR-INVALID-STATUS (err u8008))

;; Organization Status Constants
(define-constant ORG-PENDING u1)
(define-constant ORG-VERIFIED u2)
(define-constant ORG-PREMIUM u3)
(define-constant ORG-SUSPENDED u4)

;; Campaign Status Constants
(define-constant CAMPAIGN-ACTIVE u1)
(define-constant CAMPAIGN-COMPLETED u2)
(define-constant CAMPAIGN-FAILED u3)
(define-constant CAMPAIGN-REFUNDED u4)

;; Data Variables
(define-data-var next-org-id uint u1)
(define-data-var next-campaign-id uint u1)
(define-data-var next-donation-id uint u1)
(define-data-var platform-fee-rate uint u250) ;; 2.5% fee
(define-data-var total-donations uint u0)
(define-data-var total-organizations uint u0)

;; Organization Registry
(define-map organizations
    { org-id: uint }
    {
        owner: principal,
        name: (string-ascii 256),
        description: (string-ascii 1024),
        category: (string-ascii 64),
        website: (string-ascii 256),
        registration-date: uint,
        status: uint,
        total-campaigns: uint,
        total-raised: uint,
        success-rate: uint
    }
)

;; Campaign Registry
(define-map campaigns
    { campaign-id: uint }
    {
        org-id: uint,
        title: (string-ascii 256),
        description: (string-ascii 1024),
        category: (string-ascii 64),
        target-amount: uint,
        raised-amount: uint,
        start-date: uint,
        end-date: uint,
        status: uint,
        donor-count: uint,
        refund-enabled: bool
    }
)

;; Donation Records
(define-map donations
    { donation-id: uint }
    {
        campaign-id: uint,
        donor: principal,
        amount: uint,
        donation-date: uint,
        is-anonymous: bool,
        refunded: bool
    }
)

;; Campaign Milestones
(define-map milestones
    { campaign-id: uint, milestone-id: uint }
    {
        description: (string-ascii 512),
        target-percentage: uint,
        achieved: bool,
        achievement-date: (optional uint),
        funds-released: uint
    }
)

;; Organization Ratings
(define-map organization-ratings
    { org-id: uint, rater: principal }
    {
        rating: uint,
        review: (string-ascii 512),
        date: uint
    }
)

;; Campaign Donations Tracking
(define-map campaign-donors
    { campaign-id: uint, donor: principal }
    {
        total-donated: uint,
        donation-count: uint,
        first-donation: uint
    }
)

(define-data-var next-milestone-id uint u1)

;; Public Functions

;; Register a charity organization
(define-public (register-organization (name (string-ascii 256)) (description (string-ascii 1024)) (category (string-ascii 64)) (website (string-ascii 256)))
    (let
        (
            (org-id (var-get next-org-id))
        )
        (asserts! (> (len name) u0) ERR-INVALID-AMOUNT)
        (asserts! (> (len description) u0) ERR-INVALID-AMOUNT)
        
        ;; Register organization
        (map-set organizations
            { org-id: org-id }
            {
                owner: tx-sender,
                name: name,
                description: description,
                category: category,
                website: website,
                registration-date: block-height,
                status: ORG-PENDING,
                total-campaigns: u0,
                total-raised: u0,
                success-rate: u0
            }
        )
        
        ;; Update counters
        (var-set next-org-id (+ org-id u1))
        (var-set total-organizations (+ (var-get total-organizations) u1))
        
        (ok org-id)
    )
)

;; Create a fundraising campaign
(define-public (create-campaign (org-id uint) (title (string-ascii 256)) (description (string-ascii 1024)) (category (string-ascii 64)) (target-amount uint) (duration uint))
    (let
        (
            (campaign-id (var-get next-campaign-id))
            (org-data (unwrap! (map-get? organizations { org-id: org-id }) ERR-NOT-FOUND))
            (end-date (+ block-height duration))
        )
        (asserts! (is-eq tx-sender (get owner org-data)) ERR-NOT-AUTHORIZED)
        (asserts! (>= (get status org-data) ORG-VERIFIED) ERR-NOT-AUTHORIZED)
        (asserts! (> target-amount u0) ERR-INVALID-AMOUNT)
        (asserts! (> duration u0) ERR-INVALID-AMOUNT)
        
        ;; Create campaign
        (map-set campaigns
            { campaign-id: campaign-id }
            {
                org-id: org-id,
                title: title,
                description: description,
                category: category,
                target-amount: target-amount,
                raised-amount: u0,
                start-date: block-height,
                end-date: end-date,
                status: CAMPAIGN-ACTIVE,
                donor-count: u0,
                refund-enabled: true
            }
        )
        
        ;; Update organization stats
        (map-set organizations
            { org-id: org-id }
            (merge org-data { total-campaigns: (+ (get total-campaigns org-data) u1) })
        )
        
        ;; Increment counter
        (var-set next-campaign-id (+ campaign-id u1))
        
        (ok campaign-id)
    )
)

;; Make a donation to a campaign
(define-public (donate-to-campaign (campaign-id uint) (amount uint) (is-anonymous bool))
    (let
        (
            (campaign-data (unwrap! (map-get? campaigns { campaign-id: campaign-id }) ERR-NOT-FOUND))
            (org-data (unwrap! (map-get? organizations { org-id: (get org-id campaign-data) }) ERR-NOT-FOUND))
            (donation-id (var-get next-donation-id))
            (platform-fee (/ (* amount (var-get platform-fee-rate)) u10000))
            (net-donation (- amount platform-fee))
            (existing-donor (default-to
                { total-donated: u0, donation-count: u0, first-donation: u0 }
                (map-get? campaign-donors { campaign-id: campaign-id, donor: tx-sender })))
        )
        (asserts! (is-eq (get status campaign-data) CAMPAIGN-ACTIVE) ERR-CAMPAIGN-ENDED)
        (asserts! (<= block-height (get end-date campaign-data)) ERR-CAMPAIGN-ENDED)
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        
        ;; Record donation
        (map-set donations
            { donation-id: donation-id }
            {
                campaign-id: campaign-id,
                donor: tx-sender,
                amount: net-donation,
                donation-date: block-height,
                is-anonymous: is-anonymous,
                refunded: false
            }
        )
        
        ;; Update campaign stats
        (map-set campaigns
            { campaign-id: campaign-id }
            (merge campaign-data {
                raised-amount: (+ (get raised-amount campaign-data) net-donation),
                donor-count: (if (is-eq (get total-donated existing-donor) u0)
                               (+ (get donor-count campaign-data) u1)
                               (get donor-count campaign-data))
            })
        )
        
        ;; Update donor tracking
        (map-set campaign-donors
            { campaign-id: campaign-id, donor: tx-sender }
            (merge existing-donor {
                total-donated: (+ (get total-donated existing-donor) net-donation),
                donation-count: (+ (get donation-count existing-donor) u1),
                first-donation: (if (is-eq (get total-donated existing-donor) u0) block-height (get first-donation existing-donor))
            })
        )
        
        ;; Update organization stats
        (map-set organizations
            { org-id: (get org-id campaign-data) }
            (merge org-data { total-raised: (+ (get total-raised org-data) net-donation) })
        )
        
        ;; Update global stats
        (var-set total-donations (+ (var-get total-donations) net-donation))
        (var-set next-donation-id (+ donation-id u1))
        
        (ok { donation-id: donation-id, net-amount: net-donation, fee: platform-fee })
    )
)

;; Withdraw funds from completed campaign
(define-public (withdraw-campaign-funds (campaign-id uint))
    (let
        (
            (campaign-data (unwrap! (map-get? campaigns { campaign-id: campaign-id }) ERR-NOT-FOUND))
            (org-data (unwrap! (map-get? organizations { org-id: (get org-id campaign-data) }) ERR-NOT-FOUND))
        )
        (asserts! (is-eq tx-sender (get owner org-data)) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get status campaign-data) CAMPAIGN-ACTIVE) ERR-INVALID-STATUS)
        (asserts! (>= (get raised-amount campaign-data) (get target-amount campaign-data)) ERR-GOAL-NOT-REACHED)
        
        ;; Mark campaign as completed
        (map-set campaigns
            { campaign-id: campaign-id }
            (merge campaign-data { status: CAMPAIGN-COMPLETED })
        )
        
        (ok (get raised-amount campaign-data))
    )
)

;; Request refund for failed campaign
(define-public (request-refund (donation-id uint))
    (let
        (
            (donation-data (unwrap! (map-get? donations { donation-id: donation-id }) ERR-NOT-FOUND))
            (campaign-data (unwrap! (map-get? campaigns { campaign-id: (get campaign-id donation-data) }) ERR-NOT-FOUND))
        )
        (asserts! (is-eq tx-sender (get donor donation-data)) ERR-NOT-AUTHORIZED)
        (asserts! (not (get refunded donation-data)) ERR-ALREADY-EXISTS)
        (asserts! (get refund-enabled campaign-data) ERR-NOT-AUTHORIZED)
        (asserts! (or 
                   (is-eq (get status campaign-data) CAMPAIGN-FAILED)
                   (and (> block-height (get end-date campaign-data))
                        (< (get raised-amount campaign-data) (get target-amount campaign-data))))
                  ERR-INVALID-STATUS)
        
        ;; Mark donation as refunded
        (map-set donations
            { donation-id: donation-id }
            (merge donation-data { refunded: true })
        )
        
        (ok (get amount donation-data))
    )
)

;; Rate an organization
(define-public (rate-organization (org-id uint) (rating uint) (review (string-ascii 512)))
    (let
        (
            (org-data (unwrap! (map-get? organizations { org-id: org-id }) ERR-NOT-FOUND))
        )
        (asserts! (<= rating u5) ERR-INVALID-AMOUNT)
        (asserts! (> rating u0) ERR-INVALID-AMOUNT)
        
        ;; Record rating
        (map-set organization-ratings
            { org-id: org-id, rater: tx-sender }
            {
                rating: rating,
                review: review,
                date: block-height
            }
        )
        
        (ok true)
    )
)

;; Update organization verification status (admin function)
(define-public (update-organization-status (org-id uint) (new-status uint))
    (let
        (
            (org-data (unwrap! (map-get? organizations { org-id: org-id }) ERR-NOT-FOUND))
        )
        ;; TODO: Add admin authorization logic
        (asserts! (<= new-status u4) ERR-INVALID-AMOUNT)
        (asserts! (> new-status u0) ERR-INVALID-AMOUNT)
        
        ;; Update status
        (map-set organizations
            { org-id: org-id }
            (merge org-data { status: new-status })
        )
        
        (ok true)
    )
)

;; Read-only functions

;; Get organization information
(define-read-only (get-organization (org-id uint))
    (map-get? organizations { org-id: org-id })
)

;; Get campaign information
(define-read-only (get-campaign (campaign-id uint))
    (map-get? campaigns { campaign-id: campaign-id })
)

;; Get donation information
(define-read-only (get-donation (donation-id uint))
    (map-get? donations { donation-id: donation-id })
)

;; Get donor information for a campaign
(define-read-only (get-donor-info (campaign-id uint) (donor principal))
    (map-get? campaign-donors { campaign-id: campaign-id, donor: donor })
)

;; Get organization rating
(define-read-only (get-organization-rating (org-id uint) (rater principal))
    (map-get? organization-ratings { org-id: org-id, rater: rater })
)

;; Check if campaign is active
(define-read-only (is-campaign-active (campaign-id uint))
    (match (map-get? campaigns { campaign-id: campaign-id })
        campaign-data (and (is-eq (get status campaign-data) CAMPAIGN-ACTIVE)
                          (<= block-height (get end-date campaign-data)))
        false
    )
)

;; Get platform statistics
(define-read-only (get-platform-stats)
    {
        total-organizations: (var-get total-organizations),
        total-campaigns: (- (var-get next-campaign-id) u1),
        total-donations: (var-get total-donations),
        total-donation-records: (- (var-get next-donation-id) u1),
        platform-fee-rate: (var-get platform-fee-rate)
    }
)

;; Calculate campaign progress percentage
(define-read-only (get-campaign-progress (campaign-id uint))
    (match (map-get? campaigns { campaign-id: campaign-id })
        campaign-data (ok (/ (* (get raised-amount campaign-data) u10000) (get target-amount campaign-data)))
        (err ERR-NOT-FOUND)
    )
)
