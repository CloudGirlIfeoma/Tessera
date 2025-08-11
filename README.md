# Tessera - Concentrated Liquidity Protocol

Tessera is an advanced decentralized finance (DeFi) protocol built on Stacks that enables V3-style concentrated liquidity positions. Unlike traditional AMMs where liquidity is spread across the entire price curve, Tessera allows liquidity providers to concentrate their capital within specific price ranges for maximum efficiency.

## What is Concentrated Liquidity?

Concentrated liquidity allows liquidity providers (LPs) to provide liquidity within custom price ranges, offering several key advantages:

- **Capital Efficiency**: Up to 4000x more capital efficient than traditional AMMs
- **Customizable Exposure**: Choose specific price ranges based on market outlook
- **Higher Returns**: Earn more fees by concentrating liquidity where trading occurs
- **Active Management**: Dynamically adjust positions as market conditions change

## Core Features

### Position Management
- **Mint Positions**: Create new concentrated liquidity positions within specific tick ranges
- **Increase Liquidity**: Add more capital to existing positions
- **Decrease Liquidity**: Remove capital from positions while maintaining the range
- **Burn Positions**: Permanently close positions after removing all liquidity

### Advanced Pricing
- **Tick-based Pricing**: Precise price control using tick intervals
- **Sqrt Price Calculations**: Efficient price representation and calculations
- **Slippage Protection**: Built-in protection against excessive slippage
- **Dynamic Rebalancing**: Adjust positions as prices move

### Fee Collection
- **Automated Accrual**: Fees automatically accumulate to active positions
- **On-demand Collection**: Harvest earned fees at any time
- **Fee Growth Tracking**: Precise tracking of fee growth per position
- **Protocol Fees**: Configurable protocol fee structure

## Smart Contract Functions

### Position Functions

#### `mint-position`
Creates a new concentrated liquidity position within a specified price range.

```clarity
(mint-position token-a token-b fee-tier tick-lower tick-upper 
               amount-a-desired amount-b-desired amount-a-min amount-b-min 
               sqrt-price-initial)
```

#### `increase-liquidity`
Adds more liquidity to an existing position without changing the price range.

```clarity
(increase-liquidity position-id amount-a-desired amount-b-desired 
                   amount-a-min amount-b-min)
```

#### `decrease-liquidity`
Removes liquidity from a position, making tokens available for collection.

```clarity
(decrease-liquidity position-id liquidity-to-remove)
```

#### `collect-fees`
Harvests accumulated trading fees from a position.

```clarity
(collect-fees position-id)
```

#### `burn-position`
Permanently closes a position after all liquidity has been removed.

```clarity
(burn-position position-id)
```

### Query Functions

#### `get-position`
Retrieves complete information about a specific position.

```clarity
(get-position position-id)
```

#### `get-pool-data`
Returns current pool state including price, tick, and liquidity.

```clarity
(get-pool-data token-a token-b fee-tier)
```

#### `quote-amounts-for-liquidity`
Calculates token amounts needed for a given liquidity amount at current prices.

```clarity
(quote-amounts-for-liquidity token-a token-b fee-tier tick-lower tick-upper liquidity)
```

## Fee Tiers

Tessera supports multiple fee tiers to accommodate different types of trading pairs:

- **Low Fee (0.05%)**: Stable pairs and high-volume assets
- **Medium Fee (0.30%)**: Most standard trading pairs
- **High Fee (1.00%)**: Exotic or volatile pairs

## Position Economics

### Liquidity Calculation
Liquidity is calculated using the geometric mean of token amounts, adjusted for the current price relative to the position's range:

- **In Range**: Both tokens contribute to liquidity
- **Below Range**: Only token A provides liquidity
- **Above Range**: Only token B provides liquidity

### Fee Distribution
Trading fees are distributed proportionally to liquidity providers based on:
- Amount of liquidity provided
- Time liquidity was active
- Position's overlap with actual trading activity

### Impermanent Loss Considerations
Concentrated positions can experience higher impermanent loss than full-range positions, but this is offset by:
- Higher fee earnings from concentrated liquidity
- Ability to actively manage positions
- More precise control over price exposure

## Technical Architecture

### Tick System
- Prices are represented using ticks with configurable spacing
- Each tick represents a 0.01% price change
- Tick spacing ensures adequate granularity while preventing spam

### Mathematical Precision
- 6-decimal precision for all calculations
- Sqrt price representation for efficient computations
- Safe arithmetic operations with overflow protection

### Data Structures
- **Positions**: Store all position metadata and ownership
- **Ticks**: Track liquidity changes at specific price points
- **Pools**: Maintain global pool state and settings

## Security Features

### Access Control
- Position owners have exclusive control over their positions
- Protocol admin functions protected by ownership checks
- No external dependencies on price oracles

### Input Validation
- Comprehensive parameter validation on all functions
- Tick range and spacing validation
- Slippage protection on all operations
- Zero amount and overflow protections

### Error Handling
- Detailed error codes for different failure scenarios
- Graceful handling of edge cases
- Transparent error messages for debugging

## Usage Examples

### Basic Position Creation
```clarity
;; Create a position providing liquidity between $95-$105 for STX/USDC
(mint-position 'STX-TOKEN 'USDC-TOKEN u3000 -500 500 
               u1000000 u100000000 u900000 u95000000 u1000000)
```

### Adding Liquidity
```clarity
;; Add more liquidity to position #1
(increase-liquidity u1 u500000 u50000000 u450000 u47500000)
```

### Harvesting Fees
```clarity
;; Collect accumulated fees from position #1
(collect-fees u1)
```

## Gas Optimization

The contract is designed with gas efficiency in mind:
- Minimal external calls
- Efficient data structures
- Optimized mathematical operations
- Batch operations where possible

## Integration Guidelines

### For Frontend Applications
- Use read-only functions to calculate position values
- Implement slippage calculations before transactions
- Monitor position health and fee accumulation
- Provide user-friendly tick selection interfaces

### For Aggregators
- Query pool states for routing decisions
- Calculate optimal tick ranges for users
- Implement position management strategies
- Monitor fee yields across different ranges

### For Arbitrageurs
- Monitor tick liquidity for MEV opportunities
- Calculate optimal position sizes
- Track fee growth rates across different ranges


