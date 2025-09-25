;; Charity Fund Contract
;; Handle donation collection, fund allocation, impact tracking, and transparent reporting to donors

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_INVALID_AMOUNT (err u101))
(define-constant ERR_CHARITY_NOT_FOUND (err u102))
(define-constant ERR_DONATION_NOT_FOUND (err u103))
(define-constant ERR_INSUFFICIENT_FUNDS (err u104))
(define-constant ERR_INVALID_STATUS (err u105))
(define-constant ERR_CAMPAIGN_ENDED (err u106))
(define-constant ERR_GOAL_REACHED (err u107))

;; Status constants
(define-constant STATUS_PENDING u0)
(define-constant STATUS_ACTIVE u1)
(define-constant STATUS_COMPLETED u2)
(define-constant STATUS_SUSPENDED u3)

;; Data Variables
(define-data-var next-charity-id uint u1)
(define-data-var next-donation-id uint u1)
(define-data-var next-campaign-id uint u1)
(define-data-var total-donations uint u0)
(define-data-var total-allocated uint u0)
(define-data-var contract-balance uint u0)

;; Data Maps
(define-map charities
  { charity-id: uint }
  {
    name: (string-ascii 100),
    description: (string-ascii 500),
    wallet: principal,
    status: uint,
    total-received: uint,
    total-allocated: uint,
    verification-level: uint,
    created-at: uint,
    last-updated: uint
  }
)

(define-map campaigns
  { campaign-id: uint }
  {
    charity-id: uint,
    name: (string-ascii 100),
    description: (string-ascii 500),
    goal-amount: uint,
    current-amount: uint,
    status: uint,
    start-block: uint,
    end-block: uint,
    created-by: principal,
    beneficiaries-count: uint
  }
)

(define-map donations
  { donation-id: uint }
  {
    donor: principal,
    charity-id: uint,
    campaign-id: (optional uint),
    amount: uint,
    status: uint,
    donation-block: uint,
    allocated-block: (optional uint),
    impact-reported: bool
  }
)

(define-map donor-history
  { donor: principal, charity-id: uint }
  {
    total-donated: uint,
    donation-count: uint,
    last-donation: uint
  }
)

(define-map impact-reports
  { charity-id: uint, report-id: uint }
  {
    reporting-period: uint,
    funds-utilized: uint,
    beneficiaries-served: uint,
    goals-achieved: uint,
    report-hash: (string-ascii 64),
    verified: bool,
    created-at: uint
  }
)

(define-map allocation-rules
  { charity-id: uint }
  {
    min-threshold: uint,
    auto-release: bool,
    milestone-based: bool,
    verification-required: bool
  }
)

;; Public Functions

;; Register a new charity organization
(define-public (register-charity (name (string-ascii 100)) (description (string-ascii 500)) (wallet principal))
  (let
    (
      (charity-id (var-get next-charity-id))
      (current-block block-height)
    )
    (try! (is-contract-owner))
    (map-set charities
      { charity-id: charity-id }
      {
        name: name,
        description: description,
        wallet: wallet,
        status: STATUS_PENDING,
        total-received: u0,
        total-allocated: u0,
        verification-level: u1,
        created-at: current-block,
        last-updated: current-block
      }
    )
    (var-set next-charity-id (+ charity-id u1))
    (ok charity-id)
  )
)

;; Activate or update charity status
(define-public (update-charity-status (charity-id uint) (new-status uint))
  (let
    (
      (charity-data (unwrap! (map-get? charities { charity-id: charity-id }) ERR_CHARITY_NOT_FOUND))
    )
    (try! (is-contract-owner))
    (asserts! (<= new-status u3) ERR_INVALID_STATUS)
    (map-set charities
      { charity-id: charity-id }
      (merge charity-data { status: new-status, last-updated: block-height })
    )
    (ok true)
  )
)

;; Create a new campaign for a charity
(define-public (create-campaign 
    (charity-id uint) 
    (name (string-ascii 100)) 
    (description (string-ascii 500)) 
    (goal-amount uint) 
    (duration-blocks uint))
  (let
    (
      (campaign-id (var-get next-campaign-id))
      (charity-data (unwrap! (map-get? charities { charity-id: charity-id }) ERR_CHARITY_NOT_FOUND))
      (start-block block-height)
      (end-block (+ start-block duration-blocks))
    )
    (asserts! (is-eq (get status charity-data) STATUS_ACTIVE) ERR_INVALID_STATUS)
    (asserts! (> goal-amount u0) ERR_INVALID_AMOUNT)
    (map-set campaigns
      { campaign-id: campaign-id }
      {
        charity-id: charity-id,
        name: name,
        description: description,
        goal-amount: goal-amount,
        current-amount: u0,
        status: STATUS_ACTIVE,
        start-block: start-block,
        end-block: end-block,
        created-by: tx-sender,
        beneficiaries-count: u0
      }
    )
    (var-set next-campaign-id (+ campaign-id u1))
    (ok campaign-id)
  )
)

;; Make a donation to a charity or campaign
(define-public (donate (charity-id uint) (campaign-id (optional uint)) (amount uint))
  (let
    (
      (donation-id (var-get next-donation-id))
      (charity-data (unwrap! (map-get? charities { charity-id: charity-id }) ERR_CHARITY_NOT_FOUND))
    )
    (asserts! (is-eq (get status charity-data) STATUS_ACTIVE) ERR_INVALID_STATUS)
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    
    ;; Transfer funds from donor to contract
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    
    ;; Record donation
    (map-set donations
      { donation-id: donation-id }
      {
        donor: tx-sender,
        charity-id: charity-id,
        campaign-id: campaign-id,
        amount: amount,
        status: STATUS_PENDING,
        donation-block: block-height,
        allocated-block: none,
        impact-reported: false
      }
    )
    
    ;; Update charity totals
    (map-set charities
      { charity-id: charity-id }
      (merge charity-data { 
        total-received: (+ (get total-received charity-data) amount),
        last-updated: block-height
      })
    )
    
    ;; Update campaign if specified
    (match campaign-id
      camp-id (update-campaign-amount camp-id amount)
      true
    )
    
    ;; Update donor history
    (update-donor-history tx-sender charity-id amount)
    
    ;; Update global counters
    (var-set next-donation-id (+ donation-id u1))
    (var-set total-donations (+ (var-get total-donations) amount))
    (var-set contract-balance (+ (var-get contract-balance) amount))
    
    (ok donation-id)
  )
)

;; Allocate funds to charity wallet
(define-public (allocate-funds (charity-id uint) (amount uint))
  (let
    (
      (charity-data (unwrap! (map-get? charities { charity-id: charity-id }) ERR_CHARITY_NOT_FOUND))
      (charity-wallet (get wallet charity-data))
    )
    (try! (is-contract-owner))
    (asserts! (is-eq (get status charity-data) STATUS_ACTIVE) ERR_INVALID_STATUS)
    (asserts! (>= (get total-received charity-data) (+ (get total-allocated charity-data) amount)) ERR_INSUFFICIENT_FUNDS)
    
    ;; Transfer funds to charity
    (try! (as-contract (stx-transfer? amount tx-sender charity-wallet)))
    
    ;; Update charity allocation
    (map-set charities
      { charity-id: charity-id }
      (merge charity-data { 
        total-allocated: (+ (get total-allocated charity-data) amount),
        last-updated: block-height
      })
    )
    
    ;; Update global counters
    (var-set total-allocated (+ (var-get total-allocated) amount))
    (var-set contract-balance (- (var-get contract-balance) amount))
    
    (ok true)
  )
)

;; Submit impact report
(define-public (submit-impact-report 
    (charity-id uint) 
    (report-id uint)
    (reporting-period uint)
    (funds-utilized uint)
    (beneficiaries-served uint)
    (goals-achieved uint)
    (report-hash (string-ascii 64)))
  (let
    (
      (charity-data (unwrap! (map-get? charities { charity-id: charity-id }) ERR_CHARITY_NOT_FOUND))
    )
    (asserts! (is-eq (get wallet charity-data) tx-sender) ERR_UNAUTHORIZED)
    (map-set impact-reports
      { charity-id: charity-id, report-id: report-id }
      {
        reporting-period: reporting-period,
        funds-utilized: funds-utilized,
        beneficiaries-served: beneficiaries-served,
        goals-achieved: goals-achieved,
        report-hash: report-hash,
        verified: false,
        created-at: block-height
      }
    )
    (ok true)
  )
)

;; Verify impact report
(define-public (verify-impact-report (charity-id uint) (report-id uint))
  (let
    (
      (report-data (unwrap! (map-get? impact-reports { charity-id: charity-id, report-id: report-id }) ERR_DONATION_NOT_FOUND))
    )
    (try! (is-contract-owner))
    (map-set impact-reports
      { charity-id: charity-id, report-id: report-id }
      (merge report-data { verified: true })
    )
    (ok true)
  )
)

;; Read-only Functions

;; Get charity information
(define-read-only (get-charity (charity-id uint))
  (map-get? charities { charity-id: charity-id })
)

;; Get campaign information
(define-read-only (get-campaign (campaign-id uint))
  (map-get? campaigns { campaign-id: campaign-id })
)

;; Get donation information
(define-read-only (get-donation (donation-id uint))
  (map-get? donations { donation-id: donation-id })
)

;; Get donor history for a specific charity
(define-read-only (get-donor-history (donor principal) (charity-id uint))
  (map-get? donor-history { donor: donor, charity-id: charity-id })
)

;; Get impact report
(define-read-only (get-impact-report (charity-id uint) (report-id uint))
  (map-get? impact-reports { charity-id: charity-id, report-id: report-id })
)

;; Get contract statistics
(define-read-only (get-contract-stats)
  {
    total-charities: (- (var-get next-charity-id) u1),
    total-campaigns: (- (var-get next-campaign-id) u1),
    total-donations-count: (- (var-get next-donation-id) u1),
    total-donations-amount: (var-get total-donations),
    total-allocated: (var-get total-allocated),
    contract-balance: (var-get contract-balance)
  }
)

;; Check if donation goal reached for campaign
(define-read-only (is-campaign-goal-reached (campaign-id uint))
  (match (map-get? campaigns { campaign-id: campaign-id })
    campaign-data (>= (get current-amount campaign-data) (get goal-amount campaign-data))
    false
  )
)

;; Private Functions

;; Check if caller is contract owner
(define-private (is-contract-owner)
  (if (is-eq tx-sender CONTRACT_OWNER)
    (ok true)
    ERR_UNAUTHORIZED
  )
)

;; Update campaign amount
(define-private (update-campaign-amount (campaign-id uint) (amount uint))
  (match (map-get? campaigns { campaign-id: campaign-id })
    campaign-data
    (if (and (< block-height (get end-block campaign-data)) 
             (< (get current-amount campaign-data) (get goal-amount campaign-data)))
      (begin
        (map-set campaigns
          { campaign-id: campaign-id }
          (merge campaign-data { current-amount: (+ (get current-amount campaign-data) amount) })
        )
        true
      )
      false
    )
    false
  )
)

;; Update donor history
(define-private (update-donor-history (donor principal) (charity-id uint) (amount uint))
  (let
    (
      (current-history (default-to 
        { total-donated: u0, donation-count: u0, last-donation: u0 }
        (map-get? donor-history { donor: donor, charity-id: charity-id })
      ))
    )
    (map-set donor-history
      { donor: donor, charity-id: charity-id }
      {
        total-donated: (+ (get total-donated current-history) amount),
        donation-count: (+ (get donation-count current-history) u1),
        last-donation: block-height
      }
    )
  )
)
