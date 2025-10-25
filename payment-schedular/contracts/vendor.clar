;; Vendor Payment Scheduler Smart Contract
;; A robust system for scheduling and managing vendor payments

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-invalid-amount (err u103))
(define-constant err-invalid-date (err u104))
(define-constant err-already-paid (err u105))
(define-constant err-insufficient-balance (err u106))
(define-constant err-payment-not-due (err u107))
(define-constant err-already-exists (err u108))
(define-constant err-inactive (err u109))

;; Data Variables
(define-data-var payment-id-nonce uint u0)
(define-data-var contract-paused bool false)

;; Data Maps
(define-map payments
  { payment-id: uint }
  {
    vendor: principal,
    amount: uint,
    due-date: uint,
    description: (string-ascii 256),
    paid: bool,
    paid-at: (optional uint),
    created-by: principal,
    created-at: uint,
    active: bool
  }
)

(define-map vendor-balances
  { vendor: principal }
  { total-paid: uint, payment-count: uint }
)

(define-map authorized-payers
  { payer: principal }
  { authorized: bool }
)

;; Private Functions
(define-private (is-contract-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (is-authorized-payer)
  (or (is-contract-owner)
      (default-to false (get authorized (map-get? authorized-payers { payer: tx-sender }))))
)

;; Read-Only Functions
(define-read-only (get-payment (payment-id uint))
  (map-get? payments { payment-id: payment-id })
)

(define-read-only (get-vendor-balance (vendor principal))
  (default-to { total-paid: u0, payment-count: u0 }
    (map-get? vendor-balances { vendor: vendor }))
)

(define-read-only (is-payment-due (payment-id uint))
  (match (map-get? payments { payment-id: payment-id })
    payment (and 
              (not (get paid payment))
              (>= block-height (get due-date payment))
              (get active payment))
    false)
)

(define-read-only (get-contract-paused)
  (var-get contract-paused)
)

(define-read-only (get-next-payment-id)
  (var-get payment-id-nonce)
)

(define-read-only (is-payer-authorized (payer principal))
  (or (is-eq payer contract-owner)
      (default-to false (get authorized (map-get? authorized-payers { payer: payer }))))
)

;; Public Functions - Admin
(define-public (authorize-payer (payer principal))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (ok (map-set authorized-payers { payer: payer } { authorized: true }))
  )
)

(define-public (revoke-payer (payer principal))
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (ok (map-set authorized-payers { payer: payer } { authorized: false }))
  )
)

(define-public (toggle-contract-pause)
  (begin
    (asserts! (is-contract-owner) err-owner-only)
    (ok (var-set contract-paused (not (var-get contract-paused))))
  )
)

;; Public Functions - Payment Management
(define-public (schedule-payment 
    (vendor principal)
    (amount uint)
    (due-date uint)
    (description (string-ascii 256)))
  (let
    (
      (payment-id (var-get payment-id-nonce))
    )
    (asserts! (not (var-get contract-paused)) err-inactive)
    (asserts! (is-authorized-payer) err-unauthorized)
    (asserts! (> amount u0) err-invalid-amount)
    (asserts! (>= due-date block-height) err-invalid-date)
    
    (map-set payments
      { payment-id: payment-id }
      {
        vendor: vendor,
        amount: amount,
        due-date: due-date,
        description: description,
        paid: false,
        paid-at: none,
        created-by: tx-sender,
        created-at: block-height,
        active: true
      }
    )
    (var-set payment-id-nonce (+ payment-id u1))
    (ok payment-id)
  )
)

(define-public (execute-payment (payment-id uint))
  (let
    (
      (payment (unwrap! (map-get? payments { payment-id: payment-id }) err-not-found))
      (vendor (get vendor payment))
      (amount (get amount payment))
      (vendor-balance (get-vendor-balance vendor))
    )
    (asserts! (not (var-get contract-paused)) err-inactive)
    (asserts! (is-authorized-payer) err-unauthorized)
    (asserts! (get active payment) err-inactive)
    (asserts! (not (get paid payment)) err-already-paid)
    (asserts! (>= block-height (get due-date payment)) err-payment-not-due)
    
    (try! (stx-transfer? amount tx-sender vendor))
    
    (map-set payments
      { payment-id: payment-id }
      (merge payment { paid: true, paid-at: (some block-height) })
    )
    
    (map-set vendor-balances
      { vendor: vendor }
      {
        total-paid: (+ (get total-paid vendor-balance) amount),
        payment-count: (+ (get payment-count vendor-balance) u1)
      }
    )
    (ok true)
  )
)

(define-public (cancel-payment (payment-id uint))
  (let
    (
      (payment (unwrap! (map-get? payments { payment-id: payment-id }) err-not-found))
    )
    (asserts! (is-authorized-payer) err-unauthorized)
    (asserts! (not (get paid payment)) err-already-paid)
    (asserts! (get active payment) err-inactive)
    
    (ok (map-set payments
      { payment-id: payment-id }
      (merge payment { active: false })
    ))
  )
)

(define-public (update-payment-date (payment-id uint) (new-due-date uint))
  (let
    (
      (payment (unwrap! (map-get? payments { payment-id: payment-id }) err-not-found))
    )
    (asserts! (is-authorized-payer) err-unauthorized)
    (asserts! (not (get paid payment)) err-already-paid)
    (asserts! (get active payment) err-inactive)
    (asserts! (>= new-due-date block-height) err-invalid-date)
    
    (ok (map-set payments
      { payment-id: payment-id }
      (merge payment { due-date: new-due-date })
    ))
  )
)

(define-public (update-payment-amount (payment-id uint) (new-amount uint))
  (let
    (
      (payment (unwrap! (map-get? payments { payment-id: payment-id }) err-not-found))
    )
    (asserts! (is-authorized-payer) err-unauthorized)
    (asserts! (not (get paid payment)) err-already-paid)
    (asserts! (get active payment) err-inactive)
    (asserts! (> new-amount u0) err-invalid-amount)
    
    (ok (map-set payments
      { payment-id: payment-id }
      (merge payment { amount: new-amount })
    ))
  )
)

;; Batch Operations
(define-public (batch-execute-payments (payment-ids (list 20 uint)))
  (begin
    (asserts! (not (var-get contract-paused)) err-inactive)
    (asserts! (is-authorized-payer) err-unauthorized)
    (ok (map execute-payment payment-ids))
  )
)