function Get-DatabaseConfig {
    param(
        [string]$RootPath,
        [hashtable]$EnvMap
    )

    $databaseDir = Join-Path $RootPath "database"
    $csvPath = Join-Path $databaseDir "pengendalianbaranghabispakai.csv"
    $storageDir = Join-Path $RootPath "storage"
    $backupDir = Join-Path $storageDir "backups"
    $frameworkDir = Join-Path $storageDir "framework"
    $maxBackups = Get-EnvIntValue -EnvMap $EnvMap -Key "BACKUP_MAX_FILES" -DefaultValue 30 -MinValue 1 -MaxValue 500

    return @{
        Driver = "csv"
        DatabaseDirectory = $databaseDir
        CsvPath = $csvPath
        FileName = "pengendalianbaranghabispakai.csv"
        Headers = @(
            "No", "Sheet", "Tahun", "Bulan", "Tgl Terima", "Nama Barang",
            "Jumlah Unit", "Ruangan/Unit", "Tgl Pemasangan", "Keterangan", "ID"
        )
        LockRetryCount = 3
        LockRetryDelayMs = 80
        BackupDirectory = $backupDir
        MaxBackupFiles = $maxBackups
        IntegrityManifestPath = (Join-Path $frameworkDir "integrity.json")
    }
}
