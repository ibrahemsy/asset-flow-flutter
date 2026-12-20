using AssetFlow.Api.Domain;
using Microsoft.EntityFrameworkCore;

namespace AssetFlow.Api.Data;

public sealed class AssetFlowDbContext(DbContextOptions<AssetFlowDbContext> options) : DbContext(options)
{
    public DbSet<Employee> Employees => Set<Employee>();
    public DbSet<Asset> Assets => Set<Asset>();
    public DbSet<AssetAssignment> AssetAssignments => Set<AssetAssignment>();
    public DbSet<NetworkRoom> NetworkRooms => Set<NetworkRoom>();
    public DbSet<NetworkOutlet> NetworkOutlets => Set<NetworkOutlet>();
    public DbSet<NetworkDevice> NetworkDevices => Set<NetworkDevice>();
    public DbSet<NetworkCable> NetworkCables => Set<NetworkCable>();

    protected override void OnModelCreating(ModelBuilder model)
    {
        model.Entity<Employee>(e =>
        {
            e.ToTable("employees"); e.HasKey(x => x.Id);
            e.Property(x => x.EmployeeNumber).HasMaxLength(80).IsRequired();
            e.Property(x => x.FullName).HasMaxLength(240).IsRequired();
            e.HasIndex(x => x.EmployeeNumber).IsUnique();
        });
        model.Entity<Asset>(e =>
        {
            e.ToTable("assets"); e.HasKey(x => x.Id);
            e.Property(x => x.AssetTag).HasMaxLength(100).IsRequired();
            e.Property(x => x.Name).HasMaxLength(240).IsRequired();
            e.Property(x => x.SerialNumber).HasMaxLength(160);
            e.Property(x => x.Status).HasMaxLength(40).IsRequired();
            e.HasIndex(x => x.AssetTag).IsUnique();
            e.HasIndex(x => x.SerialNumber);
        });
        model.Entity<AssetAssignment>(e =>
        {
            e.ToTable("asset_assignments"); e.HasKey(x => x.Id);
            e.Property(x => x.DocumentNumber).HasMaxLength(100).IsRequired();
            e.Property(x => x.ActionType).HasMaxLength(30).IsRequired();
            e.HasOne(x => x.Asset).WithMany().HasForeignKey(x => x.AssetId).OnDelete(DeleteBehavior.Restrict);
            e.HasOne(x => x.Employee).WithMany().HasForeignKey(x => x.EmployeeId).OnDelete(DeleteBehavior.Restrict);
            e.HasIndex(x => new { x.AssetId, x.ReturnedAt });
            e.HasIndex(x => x.AssetId).IsUnique().HasFilter("\"ReturnedAt\" IS NULL");
        });
        model.Entity<NetworkRoom>(e =>
        {
            e.ToTable("network_rooms"); e.HasKey(x => x.Id);
            e.Property(x => x.Building).HasMaxLength(160).IsRequired();
            e.Property(x => x.RoomCode).HasMaxLength(80).IsRequired();
            e.HasIndex(x => new { x.Building, x.Floor, x.RoomCode }).IsUnique();
        });
        model.Entity<NetworkOutlet>(e =>
        {
            e.ToTable("network_outlets"); e.HasKey(x => x.Id);
            e.Property(x => x.OutletCode).HasMaxLength(80).IsRequired();
            e.Property(x => x.UsageType).HasMaxLength(30).IsRequired();
            e.HasOne(x => x.Room).WithMany().HasForeignKey(x => x.RoomId).OnDelete(DeleteBehavior.Restrict);
            e.HasIndex(x => new { x.RoomId, x.OutletCode }).IsUnique();
        });
        model.Entity<NetworkDevice>(e =>
        {
            e.ToTable("network_devices"); e.HasKey(x => x.Id);
            e.Property(x => x.Name).HasMaxLength(200).IsRequired();
            e.Property(x => x.DeviceType).HasMaxLength(30).IsRequired();
            e.HasIndex(x => x.ManagementAddress);
        });
        model.Entity<NetworkCable>(e =>
        {
            e.ToTable("network_cables"); e.HasKey(x => x.Id);
            e.Property(x => x.CableType).HasMaxLength(40).IsRequired();
            e.Property(x => x.FromEndpoint).HasMaxLength(200).IsRequired();
            e.Property(x => x.ToEndpoint).HasMaxLength(200).IsRequired();
            e.Property(x => x.LengthMeters).HasPrecision(10, 2);
            e.Property(x => x.Notes).HasMaxLength(1000);
        });
    }
}
