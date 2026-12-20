namespace AssetFlow.Api.Domain;

public sealed class Employee
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public required string EmployeeNumber { get; set; }
    public required string FullName { get; set; }
    public string? Department { get; set; }
    public string? JobTitle { get; set; }
    public string? Phone { get; set; }
    public string? Email { get; set; }
    public bool IsActive { get; set; } = true;
    public DateTimeOffset CreatedAt { get; set; } = DateTimeOffset.UtcNow;
}

public sealed class Asset
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public required string AssetTag { get; set; }
    public required string Name { get; set; }
    public string? Category { get; set; }
    public string? Brand { get; set; }
    public string? Model { get; set; }
    public string? SerialNumber { get; set; }
    public string Status { get; set; } = "available";
    public string? Location { get; set; }
    public DateOnly? PurchaseDate { get; set; }
    public decimal? PurchaseCost { get; set; }
    public string? Notes { get; set; }
    public DateTimeOffset CreatedAt { get; set; } = DateTimeOffset.UtcNow;
}

public sealed class AssetAssignment
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public Guid AssetId { get; set; }
    public Asset Asset { get; set; } = null!;
    public Guid EmployeeId { get; set; }
    public Employee Employee { get; set; } = null!;
    public required string DocumentNumber { get; set; }
    public string ActionType { get; set; } = "issue";
    public DateTimeOffset AssignedAt { get; set; } = DateTimeOffset.UtcNow;
    public DateTimeOffset? ReturnedAt { get; set; }
    public string? ConditionOnIssue { get; set; }
    public string? ConditionOnReturn { get; set; }
    public string? Notes { get; set; }
}

public sealed class NetworkRoom
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public required string Building { get; set; }
    public string? Floor { get; set; }
    public required string RoomCode { get; set; }
    public string? RoomName { get; set; }
}

public sealed class NetworkOutlet
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public Guid RoomId { get; set; }
    public NetworkRoom Room { get; set; } = null!;
    public required string OutletCode { get; set; }
    public string UsageType { get; set; } = "lan";
    public string? Description { get; set; }
}

public sealed class NetworkDevice
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public required string Name { get; set; }
    public string DeviceType { get; set; } = "switch";
    public string? ManagementAddress { get; set; }
    public int? PortCount { get; set; }
    public string? Location { get; set; }
}

public sealed class NetworkCable
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string CableType { get; set; } = "outlet_to_computer";
    public required string FromEndpoint { get; set; }
    public required string ToEndpoint { get; set; }
    public decimal? LengthMeters { get; set; }
    public bool IsEstimatedLength { get; set; }
    public string? Notes { get; set; }
}
