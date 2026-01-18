/**
 * ProcessBlob - Event Grid triggered function
 * 
 * This function is triggered when a blob is uploaded to the 'uploads' container.
 * It reads the blob metadata and stores it in SQL Database.
 * 
 * DEMO SCENARIO:
 * After break.ps1 runs, the SQL connection string in Key Vault will be rotated,
 * but this function will still have the OLD connection string cached.
 * This causes SQL connection failures, but Event Grid shows "delivered" 
 * because the function DID execute - it just failed internally.
 */

const sql = require('mssql');

// Cache the connection - this is the intentional "bug" for the demo
// In production, you'd use connection pooling with proper refresh logic
let cachedConnection = null;

module.exports = async function (context, eventGridEvent) {
    context.log('ProcessBlob function triggered');
    context.log('Event type:', eventGridEvent.eventType);
    context.log('Event subject:', eventGridEvent.subject);
    context.log('Event time:', eventGridEvent.eventTime);
    
    // Extract blob info from the event
    const blobUrl = eventGridEvent.data.url;
    const blobName = eventGridEvent.subject.split('/').pop();
    const contentLength = eventGridEvent.data.contentLength;
    const contentType = eventGridEvent.data.contentType || 'unknown';
    
    context.log(`Processing blob: ${blobName}`);
    context.log(`Size: ${contentLength} bytes`);
    context.log(`Content-Type: ${contentType}`);
    
    try {
        // Get SQL connection string
        // This uses the CACHED value which may be stale after secret rotation
        const connectionString = process.env.SqlConnectionString;
        
        if (!connectionString) {
            throw new Error('SQL connection string not configured');
        }
        
        context.log('Connecting to SQL Database...');
        
        // Try to use cached connection, or create new one
        if (!cachedConnection || !cachedConnection.connected) {
            context.log('Creating new SQL connection...');
            cachedConnection = await sql.connect(connectionString);
            context.log('SQL connection established');
        }
        
        // Create table if not exists
        const createTableQuery = `
            IF NOT EXISTS (SELECT * FROM sys.tables WHERE name = 'ProcessedBlobs')
            CREATE TABLE ProcessedBlobs (
                Id INT IDENTITY(1,1) PRIMARY KEY,
                BlobName NVARCHAR(500) NOT NULL,
                BlobUrl NVARCHAR(2000) NOT NULL,
                ContentLength BIGINT,
                ContentType NVARCHAR(200),
                ProcessedAt DATETIME2 DEFAULT GETUTCDATE(),
                EventTime DATETIME2
            )
        `;
        await cachedConnection.request().query(createTableQuery);
        
        // Insert record
        const insertQuery = `
            INSERT INTO ProcessedBlobs (BlobName, BlobUrl, ContentLength, ContentType, EventTime)
            VALUES (@blobName, @blobUrl, @contentLength, @contentType, @eventTime)
        `;
        
        const result = await cachedConnection.request()
            .input('blobName', sql.NVarChar, blobName)
            .input('blobUrl', sql.NVarChar, blobUrl)
            .input('contentLength', sql.BigInt, contentLength)
            .input('contentType', sql.NVarChar, contentType)
            .input('eventTime', sql.DateTime2, new Date(eventGridEvent.eventTime))
            .query(insertQuery);
        
        context.log(`Successfully processed blob: ${blobName}`);
        context.log(`Rows affected: ${result.rowsAffected}`);
        
    } catch (error) {
        // Log the error - this is what SRE Agent will find!
        context.log.error('ERROR processing blob:', error.message);
        context.log.error('Error code:', error.code);
        context.log.error('Error stack:', error.stack);
        
        // Clear cached connection on error
        if (cachedConnection) {
            try {
                await cachedConnection.close();
            } catch (e) {
                // Ignore close errors
            }
            cachedConnection = null;
        }
        
        // Re-throw to mark function as failed
        // This will be logged in Application Insights as an exception
        throw error;
    }
};
