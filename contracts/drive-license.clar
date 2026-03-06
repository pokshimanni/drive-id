;; title: DriveID - Driver License NFT System
;; version: 1.0.0
;; summary: Immutable driver license credentials as NFTs
;; description: A comprehensive driver license management system that issues, verifies, and manages driver licenses as NFTs on the Stacks blockchain

;; traits
;; No external traits used - implementing basic SIP-009 NFT functionality

;; token definitions
(define-non-fungible-token driver-license uint)

;; constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-authorized (err u101))
(define-constant err-license-exists (err u102))
(define-constant err-license-not-found (err u103))
(define-constant err-license-expired (err u104))
(define-constant err-license-revoked (err u105))
(define-constant err-invalid-renewal (err u106))
(define-constant err-transfer-restricted (err u107))
(define-constant err-invalid-data (err u108))

;; License status constants
(define-constant status-active u1)
(define-constant status-expired u2)
(define-constant status-revoked u3)
(define-constant status-suspended u4)

;; License class constants
(define-constant class-standard u1)
(define-constant class-commercial u2)
(define-constant class-motorcycle u3)
(define-constant class-cdl u4)

;; data vars
(define-data-var last-license-id uint u0)
(define-data-var total-licenses uint u0)
(define-data-var total-active-licenses uint u0)
(define-data-var contract-enabled bool true)

;; data maps
;; Authority management
(define-map authorized-authorities principal bool)
(define-map authority-info principal {
    name: (string-ascii 50),
    jurisdiction: (string-ascii 50),
    registered-at: uint,
    active: bool
})

;; License data storage
(define-map license-data uint {
    holder-name: (string-ascii 100),
    date-of-birth: uint,
    license-class: uint,
    issue-date: uint,
    expiration-date: uint,
    issuing-authority: principal,
    status: uint,
    restrictions: (string-ascii 200),
    last-updated: uint
})

;; License holder mapping
(define-map holder-licenses principal (list 10 uint))

;; License verification history
(define-map verification-log uint {
    last-verified: uint,
    verification-count: uint,
    verifier: (optional principal)
})

;; Authority statistics
(define-map authority-stats principal {
    total-issued: uint,
    total-renewed: uint,
    total-revoked: uint
})

;; public functions

;; Contract administration
(define-public (set-contract-enabled (enabled bool))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (var-set contract-enabled enabled)
        (ok enabled)
    )
)

;; Authority management functions
(define-public (register-authority (authority principal) (name (string-ascii 50)) (jurisdiction (string-ascii 50)))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (var-get contract-enabled) err-not-authorized)
        (map-set authorized-authorities authority true)
        (map-set authority-info authority {
            name: name,
            jurisdiction: jurisdiction,
            registered-at: stacks-block-height,
            active: true
        })
        (map-set authority-stats authority {
            total-issued: u0,
            total-renewed: u0,
            total-revoked: u0
        })
        (ok authority)
    )
)

(define-public (revoke-authority (authority principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (map-set authorized-authorities authority false)
        (map-set authority-info authority 
            (merge (default-to {
                name: "",
                jurisdiction: "",
                registered-at: u0,
                active: false
            } (map-get? authority-info authority)) { active: false })
        )
        (ok authority)
    )
)

;; License issuance functions
(define-public (issue-license 
    (holder principal)
    (holder-name (string-ascii 100))
    (date-of-birth uint)
    (license-class uint)
    (expiration-date uint)
    (restrictions (string-ascii 200))
)
    (let (
        (license-id (+ (var-get last-license-id) u1))
        (current-height stacks-block-height)
        (authority-authorized (default-to false (map-get? authorized-authorities tx-sender)))
    )
        (asserts! authority-authorized err-not-authorized)
        (asserts! (var-get contract-enabled) err-not-authorized)
        (asserts! (> expiration-date current-height) err-invalid-data)
        (asserts! (<= license-class class-cdl) err-invalid-data)
        (asserts! (>= license-class class-standard) err-invalid-data)
        (asserts! (> (len holder-name) u0) err-invalid-data)
        
        ;; Mint NFT
        (try! (nft-mint? driver-license license-id holder))
        
        ;; Store license data
        (map-set license-data license-id {
            holder-name: holder-name,
            date-of-birth: date-of-birth,
            license-class: license-class,
            issue-date: current-height,
            expiration-date: expiration-date,
            issuing-authority: tx-sender,
            status: status-active,
            restrictions: restrictions,
            last-updated: current-height
        })
        
        ;; Initialize verification log
        (map-set verification-log license-id {
            last-verified: u0,
            verification-count: u0,
            verifier: none
        })
        
        ;; Update holder licenses list
        (let ((current-licenses (default-to (list) (map-get? holder-licenses holder))))
            (map-set holder-licenses holder (unwrap! (as-max-len? (append current-licenses license-id) u10) err-invalid-data))
        )
        
        ;; Update counters and stats
        (var-set last-license-id license-id)
        (var-set total-licenses (+ (var-get total-licenses) u1))
        (var-set total-active-licenses (+ (var-get total-active-licenses) u1))
        
        ;; Update authority stats
        (let ((current-stats (default-to { total-issued: u0, total-renewed: u0, total-revoked: u0 } 
                             (map-get? authority-stats tx-sender))))
            (map-set authority-stats tx-sender 
                (merge current-stats { total-issued: (+ (get total-issued current-stats) u1) })
            )
        )
        
        (ok license-id)
    )
)

;; License renewal function
(define-public (renew-license (license-id uint) (new-expiration-date uint))
    (let (
        (license-info (unwrap! (map-get? license-data license-id) err-license-not-found))
        (license-owner (unwrap! (nft-get-owner? driver-license license-id) err-license-not-found))
        (authority-authorized (default-to false (map-get? authorized-authorities tx-sender)))
        (current-height stacks-block-height)
    )
        (asserts! authority-authorized err-not-authorized)
        (asserts! (var-get contract-enabled) err-not-authorized)
        (asserts! (is-eq (get issuing-authority license-info) tx-sender) err-not-authorized)
        (asserts! (is-eq (get status license-info) status-active) err-invalid-renewal)
        (asserts! (> new-expiration-date current-height) err-invalid-data)
        
        ;; Update license data
        (map-set license-data license-id 
            (merge license-info {
                expiration-date: new-expiration-date,
                last-updated: current-height
            })
        )
        
        ;; Update authority stats
        (let ((current-stats (default-to { total-issued: u0, total-renewed: u0, total-revoked: u0 } 
                             (map-get? authority-stats tx-sender))))
            (map-set authority-stats tx-sender 
                (merge current-stats { total-renewed: (+ (get total-renewed current-stats) u1) })
            )
        )
        
        (ok license-id)
    )
)

;; License revocation function
(define-public (revoke-license (license-id uint))
    (let (
        (license-info (unwrap! (map-get? license-data license-id) err-license-not-found))
        (authority-authorized (default-to false (map-get? authorized-authorities tx-sender)))
        (current-height stacks-block-height)
    )
        (asserts! authority-authorized err-not-authorized)
        (asserts! (var-get contract-enabled) err-not-authorized)
        (asserts! (is-eq (get issuing-authority license-info) tx-sender) err-not-authorized)
        (asserts! (not (is-eq (get status license-info) status-revoked)) err-license-revoked)
        
        ;; Update license status
        (map-set license-data license-id 
            (merge license-info {
                status: status-revoked,
                last-updated: current-height
            })
        )
        
        ;; Update active licenses counter
        (if (is-eq (get status license-info) status-active)
            (var-set total-active-licenses (- (var-get total-active-licenses) u1))
            true
        )
        
        ;; Update authority stats
        (let ((current-stats (default-to { total-issued: u0, total-renewed: u0, total-revoked: u0 } 
                             (map-get? authority-stats tx-sender))))
            (map-set authority-stats tx-sender 
                (merge current-stats { total-revoked: (+ (get total-revoked current-stats) u1) })
            )
        )
        
        (ok license-id)
    )
)

;; License verification function
(define-public (verify-license (license-id uint))
    (let (
        (license-info (unwrap! (map-get? license-data license-id) err-license-not-found))
        (current-log (default-to { last-verified: u0, verification-count: u0, verifier: none } 
                     (map-get? verification-log license-id)))
    )
        ;; Update verification log
        (map-set verification-log license-id {
            last-verified: stacks-block-height,
            verification-count: (+ (get verification-count current-log) u1),
            verifier: (some tx-sender)
        })
        
        (ok {
            license-id: license-id,
            holder-name: (get holder-name license-info),
            license-class: (get license-class license-info),
            status: (get status license-info),
            expiration-date: (get expiration-date license-info),
            is-valid: (and 
                (is-eq (get status license-info) status-active)
                (> (get expiration-date license-info) stacks-block-height)
            )
        })
    )
)

;; Transfer function (restricted)
(define-public (transfer (id uint) (sender principal) (recipient principal))
    (begin
        (asserts! (is-eq tx-sender sender) err-not-authorized)
        ;; Restrict transfers - licenses are tied to individuals
        err-transfer-restricted
    )
)

;; read only functions

;; SIP-009 required functions
(define-read-only (get-last-token-id)
    (ok (var-get last-license-id))
)

(define-read-only (get-token-uri (id uint))
    (ok none)
)

(define-read-only (get-owner (id uint))
    (ok (nft-get-owner? driver-license id))
)

;; License information functions
(define-read-only (get-license-info (license-id uint))
    (map-get? license-data license-id)
)

(define-read-only (get-holder-licenses (holder principal))
    (default-to (list) (map-get? holder-licenses holder))
)

(define-read-only (is-license-valid (license-id uint))
    (match (map-get? license-data license-id)
        license-info (
            and 
                (is-eq (get status license-info) status-active)
                (> (get expiration-date license-info) stacks-block-height)
        )
        false
    )
)

(define-read-only (get-license-status (license-id uint))
    (match (map-get? license-data license-id)
        license-info (ok (get status license-info))
        err-license-not-found
    )
)

;; Authority information functions
(define-read-only (is-authorized-authority (authority principal))
    (default-to false (map-get? authorized-authorities authority))
)

(define-read-only (get-authority-info (authority principal))
    (map-get? authority-info authority)
)

(define-read-only (get-authority-stats (authority principal))
    (map-get? authority-stats authority)
)

;; Contract statistics
(define-read-only (get-contract-stats)
    {
        total-licenses: (var-get total-licenses),
        total-active-licenses: (var-get total-active-licenses),
        last-license-id: (var-get last-license-id),
        contract-enabled: (var-get contract-enabled)
    }
)

(define-read-only (get-verification-history (license-id uint))
    (map-get? verification-log license-id)
)

;; Helper functions for license classification
(define-read-only (get-license-class-name (class-id uint))
    (if (is-eq class-id class-standard)
        "Standard"
        (if (is-eq class-id class-commercial)
            "Commercial"
            (if (is-eq class-id class-motorcycle)
                "Motorcycle"
                (if (is-eq class-id class-cdl)
                    "CDL"
                    "Unknown"
                )
            )
        )
    )
)

(define-read-only (get-status-name (status-id uint))
    (if (is-eq status-id status-active)
        "Active"
        (if (is-eq status-id status-expired)
            "Expired"
            (if (is-eq status-id status-revoked)
                "Revoked"
                (if (is-eq status-id status-suspended)
                    "Suspended"
                    "Unknown"
                )
            )
        )
    )
)

;; private functions

;; Update expired licenses (can be called by anyone to maintain data integrity)
(define-public (update-expired-status (license-id uint))
    (let (
        (license-info (unwrap! (map-get? license-data license-id) err-license-not-found))
        (current-height stacks-block-height)
    )
        (asserts! (and 
            (is-eq (get status license-info) status-active)
            (<= (get expiration-date license-info) current-height)
        ) err-invalid-data)
        
        ;; Update to expired status
        (map-set license-data license-id 
            (merge license-info {
                status: status-expired,
                last-updated: current-height
            })
        )
        
        ;; Update active licenses counter
        (var-set total-active-licenses (- (var-get total-active-licenses) u1))
        
        (ok license-id)
    )
)
