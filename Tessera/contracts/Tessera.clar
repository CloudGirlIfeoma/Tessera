;; Tessera - Concentrated Liquidity Protocol
;; Enables V3-style concentrated liquidity positions with precise price range control

(define-constant CONTRACT-OWNER tx-sender)

;; Error constants
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-INVALID-POSITION (err u101))
(define-constant ERR-INSUFFICIENT-LIQUIDITY (err u102))
(define-constant ERR-INVALID-PRICE-RANGE (err u103))
(define-constant ERR-POSITION-NOT-FOUND (err u104))
(define-constant ERR-ZERO-AMOUNT (err u105))
(define-constant ERR-PRICE-OUT-OF-RANGE (err u106))
(define-constant ERR-SLIPPAGE-EXCEEDED (err u107))
(define-constant ERR-POSITION-LOCKED (err u108))
(define-constant ERR-INVALID-TICK (err u109))
(define-constant ERR-TOKEN-TRANSFER-FAILED (err u110))

;; Constants for mathematical operations
(define-constant PRECISION u1000000) ;; 6 decimal precision
(define-constant MAX-TICK 887272)    ;; Maximum tick value
(define-constant MIN-TICK -887272)   ;; Minimum tick value
(define-constant TICK-SPACING u60)   ;; Tick spacing for price levels

;; Position structure
(define-map positions
  uint
  {
    owner: principal,
    token-a: principal,
    token-b: principal,
    fee-tier: uint,
    tick-lower: int,
    tick-upper: int,
    liquidity: uint,
    fee-growth-inside-a-last: uint,
    fee-growth-inside-b-last: uint,
    tokens-owed-a: uint,
    tokens-owed-b: uint,
    created-at: uint,
    is-active: bool
  }
)

;; Tick data structure
(define-map ticks
  { pool-id: uint, tick: int }
  {
    liquidity-gross: uint,
    liquidity-net: int,
    fee-growth-outside-a: uint,
    fee-growth-outside-b: uint,
    initialized: bool
  }
)

;; Pool state
(define-map pools
  { token-a: principal, token-b: principal, fee-tier: uint }
  {
    pool-id: uint,
    sqrt-price-x96: uint,
    tick: int,
    liquidity: uint,
    fee-growth-global-a: uint,
    fee-growth-global-b: uint,
    protocol-fees-a: uint,
    protocol-fees-b: uint,
    unlocked: bool
  }
)

;; Position counter
(define-data-var position-counter uint u0)

;; Pool counter
(define-data-var pool-counter uint u0)

;; Protocol fee percentage (in basis points)
(define-data-var protocol-fee-rate uint u500) ;; 5%

;; Math helper functions
(define-private (abs (x int))
  (if (< x 0) (- 0 x) x)
)

(define-private (min (a uint) (b uint))
  (if (< a b) a b)
)

(define-private (max (a uint) (b uint))
  (if (> a b) a b)
)

;; Tick math functions
(define-private (tick-to-sqrt-price (tick int))
  ;; Simplified approximation for demo - in production use precise calculation
  (let ((tick-abs (to-uint (abs tick))))
    (if (< tick 0)
      (/ PRECISION (+ u1 (/ tick-abs u100)))
      (+ PRECISION (/ tick-abs u100))
    )
  )
)

(define-private (sqrt-price-to-tick (sqrt-price uint))
  ;; Simplified approximation - reverse of tick-to-sqrt-price
  (if (> sqrt-price PRECISION)
    (to-int (* (- sqrt-price PRECISION) u100))
    (- 0 (to-int (* (/ PRECISION sqrt-price) u100)))
  )
)

(define-private (get-liquidity-for-amounts 
  (sqrt-price-a uint) 
  (sqrt-price-b uint) 
  (sqrt-price-current uint) 
  (amount-a uint) 
  (amount-b uint))
  (let (
    (sqrt-price-lower (min sqrt-price-a sqrt-price-b))
    (sqrt-price-upper (max sqrt-price-a sqrt-price-b))
  )
    (if (<= sqrt-price-current sqrt-price-lower)
      ;; All token A
      (/ (* amount-a sqrt-price-lower sqrt-price-upper) 
         (* PRECISION (- sqrt-price-upper sqrt-price-lower)))
      (if (>= sqrt-price-current sqrt-price-upper)
        ;; All token B
        (/ (* amount-b PRECISION) (- sqrt-price-upper sqrt-price-lower))
        ;; Mixed position
        (min 
          (/ (* amount-a sqrt-price-current sqrt-price-upper) 
             (* PRECISION (- sqrt-price-upper sqrt-price-current)))
          (/ (* amount-b PRECISION) (- sqrt-price-current sqrt-price-lower))
        )
      )
    )
  )
)

(define-private (get-amounts-for-liquidity 
  (sqrt-price-a uint) 
  (sqrt-price-b uint) 
  (sqrt-price-current uint) 
  (liquidity uint))
  (let (
    (sqrt-price-lower (min sqrt-price-a sqrt-price-b))
    (sqrt-price-upper (max sqrt-price-a sqrt-price-b))
  )
    (if (<= sqrt-price-current sqrt-price-lower)
      ;; All token A
      {
        amount-a: (/ (* liquidity PRECISION (- sqrt-price-upper sqrt-price-lower))
                     (* sqrt-price-lower sqrt-price-upper)),
        amount-b: u0
      }
      (if (>= sqrt-price-current sqrt-price-upper)
        ;; All token B
        {
          amount-a: u0,
          amount-b: (/ (* liquidity (- sqrt-price-upper sqrt-price-lower)) PRECISION)
        }
        ;; Mixed position
        {
          amount-a: (/ (* liquidity PRECISION (- sqrt-price-upper sqrt-price-current))
                       (* sqrt-price-current sqrt-price-upper)),
          amount-b: (/ (* liquidity (- sqrt-price-current sqrt-price-lower)) PRECISION)
        }
      )
    )
  )
)

;; Flip tick when crossing
(define-private (flip-tick (pool-id uint) (tick int))
  (let (
    (tick-data (default-to 
      { liquidity-gross: u0, liquidity-net: 0, fee-growth-outside-a: u0, 
        fee-growth-outside-b: u0, initialized: false }
      (map-get? ticks { pool-id: pool-id, tick: tick })
    ))
  )
    (map-set ticks { pool-id: pool-id, tick: tick }
      (merge tick-data { 
        fee-growth-outside-a: u0, ;; Update with actual fee growth
        fee-growth-outside-b: u0
      })
    )
  )
)

;; Initialize or get pool
(define-private (ensure-pool (token-a principal) (token-b principal) (fee-tier uint) (sqrt-price uint))
  (let (
    (pool-key { token-a: token-a, token-b: token-b, fee-tier: fee-tier })
    (existing-pool (map-get? pools pool-key))
  )
    (if (is-some existing-pool)
      (get pool-id (unwrap-panic existing-pool))
      (let ((new-pool-id (+ (var-get pool-counter) u1)))
        (map-set pools pool-key {
          pool-id: new-pool-id,
          sqrt-price-x96: sqrt-price,
          tick: (sqrt-price-to-tick sqrt-price),
          liquidity: u0,
          fee-growth-global-a: u0,
          fee-growth-global-b: u0,
          protocol-fees-a: u0,
          protocol-fees-b: u0,
          unlocked: true
        })
        (var-set pool-counter new-pool-id)
        new-pool-id
      )
    )
  )
)

;; Create a new concentrated liquidity position
(define-public (mint-position
  (token-a principal)
  (token-b principal)
  (fee-tier uint)
  (tick-lower int)
  (tick-upper int)
  (amount-a-desired uint)
  (amount-b-desired uint)
  (amount-a-min uint)
  (amount-b-min uint)
  (sqrt-price-initial uint)
)
  (let (
    (position-id (+ (var-get position-counter) u1))
    (pool-key { token-a: token-a, token-b: token-b, fee-tier: fee-tier })
    (pool-id (ensure-pool token-a token-b fee-tier sqrt-price-initial))
    (pool-data (unwrap! (map-get? pools pool-key) ERR-INVALID-POSITION))
    (sqrt-price-lower (tick-to-sqrt-price tick-lower))
    (sqrt-price-upper (tick-to-sqrt-price tick-upper))
    (sqrt-price-current (get sqrt-price-x96 pool-data))
    (liquidity (get-liquidity-for-amounts 
                 sqrt-price-lower sqrt-price-upper sqrt-price-current 
                 amount-a-desired amount-b-desired))
    (amounts (get-amounts-for-liquidity 
               sqrt-price-lower sqrt-price-upper sqrt-price-current liquidity))
  )
    ;; Validations
    (asserts! (< tick-lower tick-upper) ERR-INVALID-PRICE-RANGE)
    (asserts! (>= tick-lower MIN-TICK) ERR-INVALID-TICK)
    (asserts! (<= tick-upper MAX-TICK) ERR-INVALID-TICK)
    (asserts! (is-eq (mod (to-uint tick-lower) TICK-SPACING) u0) ERR-INVALID-TICK)
    (asserts! (is-eq (mod (to-uint tick-upper) TICK-SPACING) u0) ERR-INVALID-TICK)
    (asserts! (> liquidity u0) ERR-ZERO-AMOUNT)
    (asserts! (>= (get amount-a amounts) amount-a-min) ERR-SLIPPAGE-EXCEEDED)
    (asserts! (>= (get amount-b amounts) amount-b-min) ERR-SLIPPAGE-EXCEEDED)
    
    ;; Update tick data for lower tick
    (let (
      (tick-lower-data (default-to 
        { liquidity-gross: u0, liquidity-net: 0, fee-growth-outside-a: u0, 
          fee-growth-outside-b: u0, initialized: false }
        (map-get? ticks { pool-id: pool-id, tick: tick-lower })
      ))
    )
      (map-set ticks { pool-id: pool-id, tick: tick-lower }
        (merge tick-lower-data {
          liquidity-gross: (+ (get liquidity-gross tick-lower-data) liquidity),
          liquidity-net: (+ (get liquidity-net tick-lower-data) (to-int liquidity)),
          initialized: true
        })
      )
    )
    
    ;; Update tick data for upper tick
    (let (
      (tick-upper-data (default-to 
        { liquidity-gross: u0, liquidity-net: 0, fee-growth-outside-a: u0, 
          fee-growth-outside-b: u0, initialized: false }
        (map-get? ticks { pool-id: pool-id, tick: tick-upper })
      ))
    )
      (map-set ticks { pool-id: pool-id, tick: tick-upper }
        (merge tick-upper-data {
          liquidity-gross: (+ (get liquidity-gross tick-upper-data) liquidity),
          liquidity-net: (- (get liquidity-net tick-upper-data) (to-int liquidity)),
          initialized: true
        })
      )
    )
    
    ;; Update pool liquidity if position is in range
    (if (and (>= (get tick pool-data) tick-lower) (< (get tick pool-data) tick-upper))
      (map-set pools pool-key
        (merge pool-data { liquidity: (+ (get liquidity pool-data) liquidity) }))
      true
    )
    
    ;; Create position
    (map-set positions position-id {
      owner: tx-sender,
      token-a: token-a,
      token-b: token-b,
      fee-tier: fee-tier,
      tick-lower: tick-lower,
      tick-upper: tick-upper,
      liquidity: liquidity,
      fee-growth-inside-a-last: u0,
      fee-growth-inside-b-last: u0,
      tokens-owed-a: u0,
      tokens-owed-b: u0,
      created-at: stacks-block-height,
      is-active: true
    })
    
    (var-set position-counter position-id)
    
    ;; Log position creation
    (print {
      event: "position-minted",
      position-id: position-id,
      owner: tx-sender,
      pool-id: pool-id,
      tick-lower: tick-lower,
      tick-upper: tick-upper,
      liquidity: liquidity,
      amount-a: (get amount-a amounts),
      amount-b: (get amount-b amounts)
    })
    
    (ok {
      position-id: position-id,
      liquidity: liquidity,
      amount-a: (get amount-a amounts),
      amount-b: (get amount-b amounts)
    })
  )
)

;; Increase liquidity in existing position
(define-public (increase-liquidity
  (position-id uint)
  (amount-a-desired uint)
  (amount-b-desired uint)
  (amount-a-min uint)
  (amount-b-min uint)
)
  (let (
    (position-data (unwrap! (map-get? positions position-id) ERR-POSITION-NOT-FOUND))
    (pool-key { 
      token-a: (get token-a position-data), 
      token-b: (get token-b position-data), 
      fee-tier: (get fee-tier position-data) 
    })
    (pool-data (unwrap! (map-get? pools pool-key) ERR-INVALID-POSITION))
    (sqrt-price-lower (tick-to-sqrt-price (get tick-lower position-data)))
    (sqrt-price-upper (tick-to-sqrt-price (get tick-upper position-data)))
    (sqrt-price-current (get sqrt-price-x96 pool-data))
    (additional-liquidity (get-liquidity-for-amounts 
                            sqrt-price-lower sqrt-price-upper sqrt-price-current 
                            amount-a-desired amount-b-desired))
    (amounts (get-amounts-for-liquidity 
               sqrt-price-lower sqrt-price-upper sqrt-price-current additional-liquidity))
  )
    ;; Validations
    (asserts! (is-eq tx-sender (get owner position-data)) ERR-UNAUTHORIZED)
    (asserts! (get is-active position-data) ERR-POSITION-NOT-FOUND)
    (asserts! (> additional-liquidity u0) ERR-ZERO-AMOUNT)
    (asserts! (>= (get amount-a amounts) amount-a-min) ERR-SLIPPAGE-EXCEEDED)
    (asserts! (>= (get amount-b amounts) amount-b-min) ERR-SLIPPAGE-EXCEEDED)
    
    ;; Update position
    (map-set positions position-id
      (merge position-data {
        liquidity: (+ (get liquidity position-data) additional-liquidity)
      })
    )
    
    ;; Update pool liquidity if position is in range
    (if (and (>= (get tick pool-data) (get tick-lower position-data)) 
             (< (get tick pool-data) (get tick-upper position-data)))
      (map-set pools pool-key
        (merge pool-data { liquidity: (+ (get liquidity pool-data) additional-liquidity) }))
      true
    )
    
    (ok {
      liquidity-added: additional-liquidity,
      amount-a: (get amount-a amounts),
      amount-b: (get amount-b amounts)
    })
  )
)

;; Remove liquidity from position
(define-public (decrease-liquidity
  (position-id uint)
  (liquidity-to-remove uint)
)
  (let (
    (position-data (unwrap! (map-get? positions position-id) ERR-POSITION-NOT-FOUND))
    (pool-key { 
      token-a: (get token-a position-data), 
      token-b: (get token-b position-data), 
      fee-tier: (get fee-tier position-data) 
    })
    (pool-data (unwrap! (map-get? pools pool-key) ERR-INVALID-POSITION))
    (sqrt-price-lower (tick-to-sqrt-price (get tick-lower position-data)))
    (sqrt-price-upper (tick-to-sqrt-price (get tick-upper position-data)))
    (sqrt-price-current (get sqrt-price-x96 pool-data))
    (amounts (get-amounts-for-liquidity 
               sqrt-price-lower sqrt-price-upper sqrt-price-current liquidity-to-remove))
  )
    ;; Validations
    (asserts! (is-eq tx-sender (get owner position-data)) ERR-UNAUTHORIZED)
    (asserts! (get is-active position-data) ERR-POSITION-NOT-FOUND)
    (asserts! (> liquidity-to-remove u0) ERR-ZERO-AMOUNT)
    (asserts! (<= liquidity-to-remove (get liquidity position-data)) ERR-INSUFFICIENT-LIQUIDITY)
    
    ;; Update position
    (map-set positions position-id
      (merge position-data {
        liquidity: (- (get liquidity position-data) liquidity-to-remove),
        tokens-owed-a: (+ (get tokens-owed-a position-data) (get amount-a amounts)),
        tokens-owed-b: (+ (get tokens-owed-b position-data) (get amount-b amounts))
      })
    )
    
    ;; Update pool liquidity if position is in range
    (if (and (>= (get tick pool-data) (get tick-lower position-data)) 
             (< (get tick pool-data) (get tick-upper position-data)))
      (map-set pools pool-key
        (merge pool-data { liquidity: (- (get liquidity pool-data) liquidity-to-remove) }))
      true
    )
    
    (ok {
      liquidity-removed: liquidity-to-remove,
      amount-a: (get amount-a amounts),
      amount-b: (get amount-b amounts)
    })
  )
)

;; Collect fees from position
(define-public (collect-fees (position-id uint))
  (let (
    (position-data (unwrap! (map-get? positions position-id) ERR-POSITION-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get owner position-data)) ERR-UNAUTHORIZED)
    (asserts! (get is-active position-data) ERR-POSITION-NOT-FOUND)
    
    ;; Reset tokens owed
    (map-set positions position-id
      (merge position-data {
        tokens-owed-a: u0,
        tokens-owed-b: u0
      })
    )
    
    (ok {
      amount-a: (get tokens-owed-a position-data),
      amount-b: (get tokens-owed-b position-data)
    })
  )
)

;; Burn (close) position
(define-public (burn-position (position-id uint))
  (let (
    (position-data (unwrap! (map-get? positions position-id) ERR-POSITION-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender (get owner position-data)) ERR-UNAUTHORIZED)
    (asserts! (get is-active position-data) ERR-POSITION-NOT-FOUND)
    (asserts! (is-eq (get liquidity position-data) u0) ERR-INSUFFICIENT-LIQUIDITY)
    
    ;; Deactivate position
    (map-set positions position-id
      (merge position-data { is-active: false })
    )
    
    (ok true)
  )
)

;; Read-only functions
(define-read-only (get-position (position-id uint))
  (map-get? positions position-id)
)

(define-read-only (get-pool-data (token-a principal) (token-b principal) (fee-tier uint))
  (map-get? pools { token-a: token-a, token-b: token-b, fee-tier: fee-tier })
)

(define-read-only (get-tick-data (pool-id uint) (tick int))
  (map-get? ticks { pool-id: pool-id, tick: tick })
)

(define-read-only (quote-amounts-for-liquidity 
  (token-a principal) 
  (token-b principal) 
  (fee-tier uint)
  (tick-lower int)
  (tick-upper int) 
  (liquidity uint))
  (let (
    (pool-key { token-a: token-a, token-b: token-b, fee-tier: fee-tier })
    (pool-data (map-get? pools pool-key))
  )
    (if (is-some pool-data)
      (let (
        (sqrt-price-current (get sqrt-price-x96 (unwrap-panic pool-data)))
        (sqrt-price-lower (tick-to-sqrt-price tick-lower))
        (sqrt-price-upper (tick-to-sqrt-price tick-upper))
      )
        (some (get-amounts-for-liquidity 
                sqrt-price-lower sqrt-price-upper sqrt-price-current liquidity))
      )
      none
    )
  )
)

(define-read-only (get-protocol-fee-rate)
  (var-get protocol-fee-rate)
)

(define-read-only (get-position-count)
  (var-get position-counter)
)

(define-read-only (get-pool-count)
  (var-get pool-counter)
)

;; Admin functions
(define-public (set-protocol-fee-rate (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (asserts! (<= new-rate u1000) ERR-INVALID-POSITION) ;; Max 10%
    (var-set protocol-fee-rate new-rate)
    (ok true)
  )
)