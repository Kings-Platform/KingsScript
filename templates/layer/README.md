# Layer

A KingsScript layer. Register it with `kings layer add <path>`. The full contract is in
[Layers](https://github.com/Kings-Platform/KingsScript/blob/main/Scripts/Kings/Layer/README.md).

| File | Role |
|---|---|
| `layer.env` | `LAYER_NAME`, the name shown in `kings help` and used in logs |
| `main.sh` | The layer's commands |
| `hooks/` | Git hooks (`<hook>.sh`) |
| `checkup.sh` | Periodic tasks |
