# Bank, Rep and the garage

`scripts/progression.gd` (autoload `Progression`) is the only code that changes money, rep or ownership.

| Source | Bank | Rep |
|---|---|---|
| Race, by place | 6000 to 800, plus a tenth of the Kudos | |
| Drift zone | half the points, up to 4000 | |
| Speed trap | 400 to 3000 | |
| Escaping police | | grows with heat and chase time |

Tiers open at rep levels 4, 9 and 15. The black-market ECU, run-flats and ghost plates need levels 8, 6 and 10.

## Data
`Progression.vehicle(id)` returns a record in this shape; `data/vehicle.schema.json` is the JSON Schema.

```json
{"id": "shango", "name": "SHANGO V8", "tier": 2, "requiredRepLevel": 6, "price": 68000, "owned": false,
 "installedUpgrades": {"engine": 0, "turbo": 0, "tyres": 0, "suspension": 0, "weight": 0, "nitro": 0, "ecu": 0, "runflats": 0, "plates": 0}}
```

Catalogue facts are in `data/vehicles.json`. `owned` and `installedUpgrades` belong to the player and are in the save.

## Guarantees
- No clock and no random numbers: the same calls on the same save give the same result.
- Each change has a transaction id. Repeating an id returns the first result, so a double click or a finish that fires
  twice pays or charges once.
- A mutex serialises changes. Memory changes only after the new save is on disk and read back; the last save is kept as a backup.
- A purchase carries the price the player saw and fails if it differs.
- The checksum catches damage and casual edits. It is an offline game, so it will not stop a determined cheater.
