;; Recurring Subscription Payments Smart Contract
;; Uses manual timestamp tracking (no block-info dependencies)

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-payment-failed (err u104))
(define-constant err-not-due (err u105))
(define-constant err-inactive (err u106))
(define-constant err-invalid-interval (err u107))
(define-constant err-invalid-timestamp (err u108))

;; Data Variables
(define-data-var next-subscription-id uint u0)

;; Data Maps
(define-map subscriptions
  { subscription-id: uint }
  {
    subscriber: principal,
    merchant: principal,
    amount: uint,
    interval: uint, ;; in seconds (e.g., 2592000 for 30 days)
    start-time: uint,
    last-payment-time: uint,
    next-payment-time: uint,
    is-active: bool,
    total-payments: uint
  }
)

(define-map user-subscriptions
  { user: principal }
  { subscription-ids: (list 100 uint) }
)

(define-map merchant-subscriptions
  { merchant: principal }
  { subscription-ids: (list 100 uint) }
)

;; Payment history for auditing
(define-map payment-history
  { subscription-id: uint, payment-number: uint }
  {
    amount: uint,
    timestamp: uint,
    from: principal,
    to: principal
  }
)

;; Read-only Functions
(define-read-only (get-subscription (subscription-id uint))
  (map-get? subscriptions { subscription-id: subscription-id })
)

(define-read-only (get-user-subscriptions (user principal))
  (default-to { subscription-ids: (list) }
    (map-get? user-subscriptions { user: user }))
)

(define-read-only (get-merchant-subscriptions (merchant principal))
  (default-to { subscription-ids: (list) }
    (map-get? merchant-subscriptions { merchant: merchant }))
)

(define-read-only (is-payment-due (subscription-id uint) (current-time uint))
  (match (get-subscription subscription-id)
    subscription
      (and 
        (get is-active subscription)
        (>= current-time (get next-payment-time subscription))
      )
    false
  )
)

(define-read-only (get-next-subscription-id)
  (var-get next-subscription-id)
)

(define-read-only (get-payment-history (subscription-id uint) (payment-number uint))
  (map-get? payment-history { subscription-id: subscription-id, payment-number: payment-number })
)

(define-read-only (calculate-missed-payments (subscription-id uint) (current-time uint))
  (match (get-subscription subscription-id)
    subscription
      (if (get is-active subscription)
        (let
          (
            (time-diff (- current-time (get last-payment-time subscription)))
            (interval (get interval subscription))
          )
          (if (>= time-diff interval)
            (ok (/ time-diff interval))
            (ok u0)
          )
        )
        (ok u0)
      )
    err-not-found
  )
)

;; Public Functions
(define-public (create-subscription 
  (merchant principal)
  (amount uint)
  (interval uint) ;; interval in seconds
  (start-time uint)) ;; Unix timestamp when subscription starts
  (let
    (
      (subscription-id (var-get next-subscription-id))
      (subscriber tx-sender)
    )
    ;; Validate interval (minimum 1 hour = 3600 seconds)
    (asserts! (>= interval u3600) err-invalid-interval)
    
    ;; Validate start time is not zero
    (asserts! (> start-time u0) err-invalid-timestamp)
    
    ;; Create subscription
    (map-set subscriptions
      { subscription-id: subscription-id }
      {
        subscriber: subscriber,
        merchant: merchant,
        amount: amount,
        interval: interval,
        start-time: start-time,
        last-payment-time: start-time,
        next-payment-time: (+ start-time interval),
        is-active: true,
        total-payments: u0
      }
    )
    
    ;; Update user subscriptions
    (match (map-get? user-subscriptions { user: subscriber })
      existing-subs
        (map-set user-subscriptions
          { user: subscriber }
          { subscription-ids: (unwrap-panic (as-max-len? 
            (append (get subscription-ids existing-subs) subscription-id) u100)) }
        )
      (map-set user-subscriptions
        { user: subscriber }
        { subscription-ids: (list subscription-id) }
      )
    )
    
    ;; Update merchant subscriptions
    (match (map-get? merchant-subscriptions { merchant: merchant })
      existing-subs
        (map-set merchant-subscriptions
          { merchant: merchant }
          { subscription-ids: (unwrap-panic (as-max-len? 
            (append (get subscription-ids existing-subs) subscription-id) u100)) }
        )
      (map-set merchant-subscriptions
        { merchant: merchant }
        { subscription-ids: (list subscription-id) }
      )
    )
    
    ;; Increment subscription ID counter
    (var-set next-subscription-id (+ subscription-id u1))
    
    (ok subscription-id)
  )
)

(define-public (process-payment (subscription-id uint) (current-time uint))
  (let
    (
      (subscription (unwrap! (get-subscription subscription-id) err-not-found))
    )
    ;; Check if subscription is active
    (asserts! (get is-active subscription) err-inactive)
    
    ;; Validate timestamp
    (asserts! (> current-time u0) err-invalid-timestamp)
    
    ;; Check if payment is due
    (asserts! (>= current-time (get next-payment-time subscription)) err-not-due)
    
    ;; Ensure timestamp is after last payment
    (asserts! (>= current-time (get last-payment-time subscription)) err-invalid-timestamp)
    
    ;; Transfer payment from subscriber to merchant
    (try! (stx-transfer? 
      (get amount subscription)
      (get subscriber subscription)
      (get merchant subscription)
    ))
    
    ;; Record payment in history
    (map-set payment-history
      { subscription-id: subscription-id, payment-number: (+ (get total-payments subscription) u1) }
      {
        amount: (get amount subscription),
        timestamp: current-time,
        from: (get subscriber subscription),
        to: (get merchant subscription)
      }
    )
    
    ;; Update subscription
    (map-set subscriptions
      { subscription-id: subscription-id }
      (merge subscription {
        last-payment-time: current-time,
        next-payment-time: (+ current-time (get interval subscription)),
        total-payments: (+ (get total-payments subscription) u1)
      })
    )
    
    (ok true)
  )
)

(define-public (process-multiple-payments 
  (subscription-id uint) 
  (current-time uint)
  (num-payments uint))
  (let
    (
      (subscription (unwrap! (get-subscription subscription-id) err-not-found))
      (payment-amount (* (get amount subscription) num-payments))
    )
    ;; Check if subscription is active
    (asserts! (get is-active subscription) err-inactive)
    
    ;; Validate timestamp
    (asserts! (> current-time u0) err-invalid-timestamp)
    
    ;; Check if multiple payments are due
    (asserts! (>= current-time (+ (get last-payment-time subscription) 
                                   (* (get interval subscription) num-payments))) err-not-due)
    
    ;; Transfer total payment amount
    (try! (stx-transfer? 
      payment-amount
      (get subscriber subscription)
      (get merchant subscription)
    ))
    
    ;; Update subscription with all missed payments
    (map-set subscriptions
      { subscription-id: subscription-id }
      (merge subscription {
        last-payment-time: current-time,
        next-payment-time: (+ current-time (get interval subscription)),
        total-payments: (+ (get total-payments subscription) num-payments)
      })
    )
    
    (ok true)
  )
)

(define-public (cancel-subscription (subscription-id uint))
  (let
    (
      (subscription (unwrap! (get-subscription subscription-id) err-not-found))
    )
    ;; Only subscriber can cancel
    (asserts! (is-eq tx-sender (get subscriber subscription)) err-unauthorized)
    
    ;; Deactivate subscription
    (map-set subscriptions
      { subscription-id: subscription-id }
      (merge subscription { is-active: false })
    )
    
    (ok true)
  )
)

(define-public (reactivate-subscription (subscription-id uint) (current-time uint))
  (let
    (
      (subscription (unwrap! (get-subscription subscription-id) err-not-found))
    )
    ;; Only subscriber can reactivate
    (asserts! (is-eq tx-sender (get subscriber subscription)) err-unauthorized)
    
    ;; Validate timestamp
    (asserts! (> current-time u0) err-invalid-timestamp)
    
    ;; Reactivate subscription and reset next payment time
    (map-set subscriptions
      { subscription-id: subscription-id }
      (merge subscription {
        is-active: true,
        last-payment-time: current-time,
        next-payment-time: (+ current-time (get interval subscription))
      })
    )
    
    (ok true)
  )
)

(define-public (update-subscription-amount 
  (subscription-id uint)
  (new-amount uint))
  (let
    (
      (subscription (unwrap! (get-subscription subscription-id) err-not-found))
    )
    ;; Only merchant can update amount
    (asserts! (is-eq tx-sender (get merchant subscription)) err-unauthorized)
    
    ;; Update subscription amount
    (map-set subscriptions
      { subscription-id: subscription-id }
      (merge subscription { amount: new-amount })
    )
    
    (ok true)
  )
)

(define-public (update-subscription-interval 
  (subscription-id uint)
  (new-interval uint)
  (current-time uint))
  (let
    (
      (subscription (unwrap! (get-subscription subscription-id) err-not-found))
    )
    ;; Only merchant can update interval
    (asserts! (is-eq tx-sender (get merchant subscription)) err-unauthorized)
    
    ;; Validate new interval
    (asserts! (>= new-interval u3600) err-invalid-interval)
    
    ;; Update subscription interval and recalculate next payment
    (map-set subscriptions
      { subscription-id: subscription-id }
      (merge subscription { 
        interval: new-interval,
        next-payment-time: (+ current-time new-interval)
      })
    )
    
    (ok true)
  )
)