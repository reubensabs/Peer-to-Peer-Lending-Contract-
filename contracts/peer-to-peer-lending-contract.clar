(define-constant CONTRACT_OWNER tx-sender)

(define-constant ERR_UNAUTHORIZED (err u1001))
(define-constant ERR_LOAN_NOT_FOUND (err u1002))
(define-constant ERR_LOAN_ALREADY_FUNDED (err u1003))
(define-constant ERR_LOAN_NOT_FUNDED (err u1004))
(define-constant ERR_INSUFFICIENT_FUNDS (err u1005))
(define-constant ERR_LOAN_EXPIRED (err u1006))
(define-constant ERR_INVALID_AMOUNT (err u1007))
(define-constant ERR_SELF_FUNDING (err u1008))
(define-constant ERR_ALREADY_REPAID (err u1009))
(define-constant ERR_INSUFFICIENT_COLLATERAL (err u1010))
(define-constant ERR_COLLATERAL_SEIZED (err u1011))
(define-constant ERR_INSURANCE_NOT_FOUND (err u1012))
(define-constant ERR_INSURANCE_ALREADY_PURCHASED (err u1013))
(define-constant ERR_INSURANCE_NOT_PURCHASED (err u1014))
(define-constant ERR_REFINANCE_NOT_FOUND (err u1015))
(define-constant ERR_REFINANCE_ALREADY_EXISTS (err u1016))
(define-constant ERR_REFINANCE_INVALID_TERMS (err u1017))
(define-constant ERR_REFINANCE_UNAUTHORIZED (err u1018))
(define-constant ERR_OPEN_LOAN_NOT_EXPIRED (err u1019))
(define-constant ERR_INVALID_TRANSFER (err u1020))
(define-constant OPEN_LOAN_EXPIRY_BLOCKS u1000)

(define-data-var loan-counter uint u0)

(define-map loans
  uint
  {
    borrower: principal,
    lender: (optional principal),
    amount: uint,
    interest-rate: uint,
    duration: uint,
    collateral-amount: uint,
    created-at: uint,
    funded-at: (optional uint),
    repaid-at: (optional uint),
    status: (string-ascii 20),
    collateral-seized: bool
  }
)

(define-map user-balances principal uint)

(define-map collateral-deposits principal uint)

(define-map loan-insurance
  uint
  {
    lender: principal,
    premium-paid: uint,
    coverage-amount: uint,
    purchased-at: uint
  }
)

(define-map refinance-requests
  uint
  {
    original-lender: principal,
    new-lender: principal,
    new-interest-rate: uint,
    new-duration: uint,
    proposed-at: uint,
    status: (string-ascii 20)
  }
)

(define-data-var insurance-pool uint u0)

(define-private (get-balance (user principal))
  (default-to u0 (map-get? user-balances user))
)

(define-private (get-collateral (user principal))
  (default-to u0 (map-get? collateral-deposits user))
)

(define-private (set-balance (user principal) (amount uint))
  (map-set user-balances user amount)
)

(define-private (set-collateral (user principal) (amount uint))
  (map-set collateral-deposits user amount)
)

(define-private (calculate-repayment-amount (amount uint) (interest-rate uint))
  (+ amount (/ (* amount interest-rate) u10000))
)

(define-private (calculate-insurance-premium (loan-amount uint))
  (/ (* loan-amount u300) u10000)
)

(define-read-only (get-loan (loan-id uint))
  (map-get? loans loan-id)
)

(define-read-only (get-user-balance (user principal))
  (get-balance user)
)

(define-read-only (get-user-collateral (user principal))
  (get-collateral user)
)

(define-read-only (get-loan-insurance (loan-id uint))
  (map-get? loan-insurance loan-id)
)

(define-read-only (get-insurance-pool-balance)
  (var-get insurance-pool)
)

(define-read-only (get-current-loan-id)
  (var-get loan-counter)
)

(define-public (deposit-funds (amount uint))
  (begin
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (set-balance tx-sender (+ (get-balance tx-sender) amount))
    (ok amount)
  )
)

(define-public (withdraw-funds (amount uint))
  (let
    (
      (current-balance (get-balance tx-sender))
    )
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (>= current-balance amount) ERR_INSUFFICIENT_FUNDS)
    (try! (as-contract (stx-transfer? amount tx-sender tx-sender)))
    (set-balance tx-sender (- current-balance amount))
    (ok amount)
  )
)

(define-public (deposit-collateral (amount uint))
  (begin
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (set-collateral tx-sender (+ (get-collateral tx-sender) amount))
    (ok amount)
  )
)

(define-public (withdraw-collateral (amount uint))
  (let
    (
      (current-collateral (get-collateral tx-sender))
    )
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (>= current-collateral amount) ERR_INSUFFICIENT_COLLATERAL)
    (try! (as-contract (stx-transfer? amount tx-sender tx-sender)))
    (set-collateral tx-sender (- current-collateral amount))
    (ok amount)
  )
)

(define-public (create-loan-request (amount uint) (interest-rate uint) (duration uint) (collateral-amount uint))
  (let
    (
      (loan-id (+ (var-get loan-counter) u1))
      (current-collateral (get-collateral tx-sender))
    )
    (asserts! (> amount u0) ERR_INVALID_AMOUNT)
    (asserts! (> duration u0) ERR_INVALID_AMOUNT)
    (asserts! (>= current-collateral collateral-amount) ERR_INSUFFICIENT_COLLATERAL)
    
    (map-set loans loan-id
      {
        borrower: tx-sender,
        lender: none,
        amount: amount,
        interest-rate: interest-rate,
        duration: duration,
        collateral-amount: collateral-amount,
        created-at: stacks-block-height,
        funded-at: none,
        repaid-at: none,
        status: "open",
        collateral-seized: false
      }
    )
    
    (set-collateral tx-sender (- current-collateral collateral-amount))
    (var-set loan-counter loan-id)
    (ok loan-id)
  )
)

(define-public (fund-loan (loan-id uint))
  (let
    (
      (loan (unwrap! (map-get? loans loan-id) ERR_LOAN_NOT_FOUND))
      (lender-balance (get-balance tx-sender))
    )
    (asserts! (is-eq (get status loan) "open") ERR_LOAN_ALREADY_FUNDED)
    (asserts! (not (is-eq tx-sender (get borrower loan))) ERR_SELF_FUNDING)
    (asserts! (>= lender-balance (get amount loan)) ERR_INSUFFICIENT_FUNDS)
    
    (set-balance tx-sender (- lender-balance (get amount loan)))
    (set-balance (get borrower loan) (+ (get-balance (get borrower loan)) (get amount loan)))
    
    (map-set loans loan-id
      (merge loan {
        lender: (some tx-sender),
        funded-at: (some stacks-block-height),
        status: "funded"
      })
    )
    
    (ok loan-id)
  )
)

(define-public (repay-loan (loan-id uint))
  (let
    (
      (loan (unwrap! (map-get? loans loan-id) ERR_LOAN_NOT_FOUND))
      (repayment-amount (calculate-repayment-amount (get amount loan) (get interest-rate loan)))
      (borrower-balance (get-balance tx-sender))
      (lender (unwrap! (get lender loan) ERR_LOAN_NOT_FUNDED))
    )
    (asserts! (is-eq tx-sender (get borrower loan)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status loan) "funded") ERR_ALREADY_REPAID)
    (asserts! (>= borrower-balance repayment-amount) ERR_INSUFFICIENT_FUNDS)
    
    (set-balance tx-sender (- borrower-balance repayment-amount))
    (set-balance lender (+ (get-balance lender) repayment-amount))
    (set-collateral tx-sender (+ (get-collateral tx-sender) (get collateral-amount loan)))
    
    (map-set loans loan-id
      (merge loan {
        repaid-at: (some stacks-block-height),
        status: "repaid"
      })
    )
    
    (ok repayment-amount)
  )
)

(define-public (seize-collateral (loan-id uint))
  (let
    (
      (loan (unwrap! (map-get? loans loan-id) ERR_LOAN_NOT_FOUND))
      (lender (unwrap! (get lender loan) ERR_LOAN_NOT_FUNDED))
      (funded-at (unwrap! (get funded-at loan) ERR_LOAN_NOT_FUNDED))
      (expiration-block (+ funded-at (get duration loan)))
    )
    (asserts! (is-eq tx-sender lender) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status loan) "funded") ERR_ALREADY_REPAID)
    (asserts! (>= stacks-block-height expiration-block) ERR_LOAN_EXPIRED)
    (asserts! (not (get collateral-seized loan)) ERR_COLLATERAL_SEIZED)
    
    (set-balance lender (+ (get-balance lender) (get collateral-amount loan)))
    
    (map-set loans loan-id
      (merge loan {
        status: "defaulted",
        collateral-seized: true
      })
    )
    
    (ok (get collateral-amount loan))
  )
)

(define-public (cancel-loan-request (loan-id uint))
  (let
    (
      (loan (unwrap! (map-get? loans loan-id) ERR_LOAN_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get borrower loan)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status loan) "open") ERR_LOAN_ALREADY_FUNDED)
    
    (set-collateral tx-sender (+ (get-collateral tx-sender) (get collateral-amount loan)))
    
    (map-set loans loan-id
      (merge loan { status: "cancelled" })
    )
    
    (ok loan-id)
  )
)

(define-public (close-expired-open-loan (loan-id uint))
  (let
    (
      (loan (unwrap! (map-get? loans loan-id) ERR_LOAN_NOT_FOUND))
      (created-at (get created-at loan))
      (expiration-block (+ created-at OPEN_LOAN_EXPIRY_BLOCKS))
      (borrower (get borrower loan))
      (collateral (get collateral-amount loan))
    )
    (asserts! (is-eq (get status loan) "open") ERR_LOAN_ALREADY_FUNDED)
    (asserts! (>= stacks-block-height expiration-block) ERR_OPEN_LOAN_NOT_EXPIRED)
    (set-collateral borrower (+ (get-collateral borrower) collateral))
    (map-set loans loan-id (merge loan { status: "expired" }))
    (ok loan-id)
  )
)

(define-read-only (calculate-loan-repayment (loan-id uint))
  (let
    (
      (loan (unwrap! (map-get? loans loan-id) ERR_LOAN_NOT_FOUND))
    )
    (ok (calculate-repayment-amount (get amount loan) (get interest-rate loan)))
  )
)

(define-read-only (is-loan-expired (loan-id uint))
  (let
    (
      (loan (unwrap! (map-get? loans loan-id) ERR_LOAN_NOT_FOUND))
      (funded-at (get funded-at loan))
    )
    (match funded-at
      some-funded-at (ok (>= stacks-block-height (+ some-funded-at (get duration loan))))
      (err u4001)
    )
  )
)

(define-read-only (get-loan-status (loan-id uint))
  (let
    (
      (loan (unwrap! (map-get? loans loan-id) ERR_LOAN_NOT_FOUND))
    )
    (ok (get status loan))
  )
)

(define-read-only (get-active-loans (user principal))
  (let
    (
      (counter (var-get loan-counter))
    )
    (filter-loans-by-status user "funded" u1 counter)
  )
)

(define-private (filter-loans-by-status (user principal) (target-status (string-ascii 20)) (start uint) (end uint))
  (fold check-loan-for-user (list u1 u2 u3 u4 u5 u6 u7 u8 u9 u10) (list))
)

(define-private (check-loan-for-user (loan-id uint) (acc (list 10 uint)))
  (let
    (
      (loan-opt (map-get? loans loan-id))
    )
    (match loan-opt
      some-loan 
        (if (and 
          (or (is-eq (get borrower some-loan) tx-sender) 
              (is-eq (unwrap-panic (get lender some-loan)) tx-sender))
          (is-eq (get status some-loan) "funded"))
          (unwrap-panic (as-max-len? (append acc loan-id) u10))
          acc)
      acc
    )
  )
)

(define-public (purchase-insurance (loan-id uint))
  (let
    (
      (loan (unwrap! (map-get? loans loan-id) ERR_LOAN_NOT_FOUND))
      (premium (calculate-insurance-premium (get amount loan)))
      (lender-balance (get-balance tx-sender))
    )
    (asserts! (is-eq tx-sender (unwrap! (get lender loan) ERR_LOAN_NOT_FUNDED)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status loan) "funded") ERR_LOAN_NOT_FUNDED)
    (asserts! (is-none (map-get? loan-insurance loan-id)) ERR_INSURANCE_ALREADY_PURCHASED)
    (asserts! (>= lender-balance premium) ERR_INSUFFICIENT_FUNDS)
    
    (set-balance tx-sender (- lender-balance premium))
    (var-set insurance-pool (+ (var-get insurance-pool) premium))
    
    (map-set loan-insurance loan-id {
      lender: tx-sender,
      premium-paid: premium,
      coverage-amount: (get amount loan),
      purchased-at: stacks-block-height
    })
    
    (ok premium)
  )
)

(define-public (claim-insurance (loan-id uint))
  (let
    (
      (loan (unwrap! (map-get? loans loan-id) ERR_LOAN_NOT_FOUND))
      (insurance (unwrap! (map-get? loan-insurance loan-id) ERR_INSURANCE_NOT_PURCHASED))
      (current-pool (var-get insurance-pool))
    )
    (asserts! (is-eq tx-sender (get lender insurance)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status loan) "defaulted") ERR_LOAN_NOT_FOUND)
    (asserts! (>= current-pool (get coverage-amount insurance)) ERR_INSUFFICIENT_FUNDS)
    
    (set-balance tx-sender (+ (get-balance tx-sender) (get coverage-amount insurance)))
    (var-set insurance-pool (- current-pool (get coverage-amount insurance)))
    
    (map-delete loan-insurance loan-id)
    
    (ok (get coverage-amount insurance))
  )
)

(define-read-only (get-refinance-request (loan-id uint))
  (map-get? refinance-requests loan-id)
)

(define-public (propose-refinance (loan-id uint) (new-interest-rate uint) (new-duration uint) (new-lender principal))
  (let
    (
      (loan (unwrap! (map-get? loans loan-id) ERR_LOAN_NOT_FOUND))
      (current-lender (unwrap! (get lender loan) ERR_LOAN_NOT_FUNDED))
    )
    (asserts! (is-eq tx-sender (get borrower loan)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status loan) "funded") ERR_LOAN_NOT_FUNDED)
    (asserts! (is-none (map-get? refinance-requests loan-id)) ERR_REFINANCE_ALREADY_EXISTS)
    (asserts! (not (is-eq new-lender current-lender)) ERR_REFINANCE_INVALID_TERMS)
    (asserts! (> new-duration u0) ERR_INVALID_AMOUNT)

    (map-set refinance-requests loan-id {
      original-lender: current-lender,
      new-lender: new-lender,
      new-interest-rate: new-interest-rate,
      new-duration: new-duration,
      proposed-at: stacks-block-height,
      status: "pending"
    })

    (ok loan-id)
  )
)

(define-public (accept-refinance (loan-id uint))
  (let
    (
      (loan (unwrap! (map-get? loans loan-id) ERR_LOAN_NOT_FOUND))
      (refinance (unwrap! (map-get? refinance-requests loan-id) ERR_REFINANCE_NOT_FOUND))
      (new-lender-balance (get-balance tx-sender))
      (original-lender (get original-lender refinance))
      (loan-amount (get amount loan))
    )
    (asserts! (is-eq tx-sender (get new-lender refinance)) ERR_REFINANCE_UNAUTHORIZED)
    (asserts! (is-eq (get status refinance) "pending") ERR_REFINANCE_NOT_FOUND)
    (asserts! (>= new-lender-balance loan-amount) ERR_INSUFFICIENT_FUNDS)

    (set-balance tx-sender (- new-lender-balance loan-amount))
    (set-balance original-lender (+ (get-balance original-lender) loan-amount))

    (map-set loans loan-id
      (merge loan {
        lender: (some tx-sender),
        interest-rate: (get new-interest-rate refinance),
        duration: (get new-duration refinance),
        funded-at: (some stacks-block-height)
      })
    )

    (map-delete refinance-requests loan-id)

    (ok loan-id)
  )
)

(define-public (cancel-refinance (loan-id uint))
  (let
    (
      (loan (unwrap! (map-get? loans loan-id) ERR_LOAN_NOT_FOUND))
      (refinance (unwrap! (map-get? refinance-requests loan-id) ERR_REFINANCE_NOT_FOUND))
    )
    (asserts! (is-eq tx-sender (get borrower loan)) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status refinance) "pending") ERR_REFINANCE_NOT_FOUND)

    (map-delete refinance-requests loan-id)

    (ok loan-id)
  )
)

(define-public (transfer-loan (loan-id uint) (new-lender principal))
  (let
    (
      (loan (unwrap! (map-get? loans loan-id) ERR_LOAN_NOT_FOUND))
      (current-lender (unwrap! (get lender loan) ERR_LOAN_NOT_FUNDED))
    )
    (asserts! (is-eq tx-sender current-lender) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status loan) "funded") ERR_LOAN_NOT_FUNDED)
    (asserts! (is-none (map-get? refinance-requests loan-id)) ERR_INVALID_TRANSFER)
    (asserts! (not (is-eq new-lender (get borrower loan))) ERR_INVALID_TRANSFER)
    (asserts! (not (is-eq new-lender current-lender)) ERR_INVALID_TRANSFER)
    
    (map-set loans loan-id
      (merge loan { lender: (some new-lender) })
    )
    
    (ok loan-id)
  )
)

(define-public (emergency-withdraw)
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (try! (as-contract (stx-transfer? (stx-get-balance tx-sender) tx-sender CONTRACT_OWNER)))
    (ok true)
  )
)

;; Loan Trading Feature
(define-constant ERR_LOAN_NOT_LISTED (err u1020))
(define-constant ERR_PRICE_MUST_BE_POSITIVE (err u1021))
(define-constant ERR_CANNOT_BUY_OWN_LOAN (err u1022))

(define-map loan-listings
  uint
  {
    price: uint,
    seller: principal
  }
)

(define-read-only (get-loan-listing (loan-id uint))
  (map-get? loan-listings loan-id)
)

(define-public (list-loan-for-sale (loan-id uint) (price uint))
  (let
    (
      (loan (unwrap! (map-get? loans loan-id) ERR_LOAN_NOT_FOUND))
      (lender (unwrap! (get lender loan) ERR_LOAN_NOT_FUNDED))
    )
    (asserts! (is-eq tx-sender lender) ERR_UNAUTHORIZED)
    (asserts! (is-eq (get status loan) "funded") ERR_LOAN_NOT_FUNDED)
    (asserts! (> price u0) ERR_PRICE_MUST_BE_POSITIVE)
    
    (map-set loan-listings loan-id {
      price: price,
      seller: tx-sender
    })
    
    (ok loan-id)
  )
)

(define-public (cancel-loan-listing (loan-id uint))
  (let
    (
      (listing (unwrap! (map-get? loan-listings loan-id) ERR_LOAN_NOT_LISTED))
    )
    (asserts! (is-eq tx-sender (get seller listing)) ERR_UNAUTHORIZED)
    (map-delete loan-listings loan-id)
    (ok loan-id)
  )
)

(define-public (buy-loan (loan-id uint))
  (let
    (
      (listing (unwrap! (map-get? loan-listings loan-id) ERR_LOAN_NOT_LISTED))
      (loan (unwrap! (map-get? loans loan-id) ERR_LOAN_NOT_FOUND))
      (buyer-balance (get-balance tx-sender))
      (price (get price listing))
      (seller (get seller listing))
    )
    (asserts! (not (is-eq tx-sender seller)) ERR_CANNOT_BUY_OWN_LOAN)
    (asserts! (>= buyer-balance price) ERR_INSUFFICIENT_FUNDS)
    (asserts! (is-eq (get status loan) "funded") ERR_LOAN_NOT_FUNDED)
    
    (set-balance tx-sender (- buyer-balance price))
    (set-balance seller (+ (get-balance seller) price))
    
    (map-set loans loan-id 
      (merge loan { lender: (some tx-sender) })
    )
    
    (map-delete loan-listings loan-id)
    
    (ok loan-id)
  )
)