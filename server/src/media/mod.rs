pub mod audio;
pub mod file;
pub mod mp4;
pub mod process;
pub mod retention;
pub mod routes;
pub mod video;

use std::path::{Path, PathBuf};

use async_trait::async_trait;
use uuid::Uuid;

/// Blob storage for media files. Local disk now; S3 later behind the same trait.
#[async_trait]
pub trait MediaStore: Send + Sync {
    async fn put(&self, key: &str, bytes: Vec<u8>) -> anyhow::Result<()>;
    async fn get(&self, key: &str) -> anyhow::Result<Vec<u8>>;
    /// Removes a file; a missing one is not an error.
    async fn delete(&self, key: &str) -> anyhow::Result<()>;
    /// Size in bytes of a stored file.
    async fn len(&self, key: &str) -> anyhow::Result<u64>;
    /// `len` bytes from `start`, read as they are sent: a video is never held in memory.
    async fn read_range(&self, key: &str, start: u64, len: u64) -> anyhow::Result<MediaReader>;
    /// A new path where an upload is written as it arrives (`put_file` then moves it in place). The caller deletes
    /// it if it is not moved.
    async fn temp_path(&self) -> anyhow::Result<PathBuf>;
    /// Moves a file written at a `temp_path` to `key`.
    async fn put_file(&self, key: &str, temp: &Path) -> anyhow::Result<()>;
}

pub type MediaReader = std::pin::Pin<Box<dyn tokio::io::AsyncRead + Send>>;

/// A temporary upload, deleted when dropped unless it was moved in place.
pub struct TempFile(pub PathBuf);

impl Drop for TempFile {
    fn drop(&mut self) {
        let _ = std::fs::remove_file(&self.0);
    }
}

/// `ab/cd/<uuid>.jpg` and `ab/cd/<uuid>_thumb.jpg`: two-level fan-out keeps directories small.
pub fn storage_keys(id: Uuid) -> (String, String) {
    image_keys(id, "jpg")
}

/// `ab/cd/<uuid>.<extension>` and `ab/cd/<uuid>_thumb.jpg`: an animated GIF or WebP keeps its own extension, its
/// thumbnail is a JPEG.
pub fn image_keys(id: Uuid, extension: &str) -> (String, String) {
    let s = id.simple().to_string();
    let dir = format!("{}/{}", &s[0..2], &s[2..4]);
    (format!("{dir}/{id}.{extension}"), format!("{dir}/{id}_thumb.jpg"))
}

/// `ab/cd/<uuid>.m4a`: a voice recording, stored as uploaded. No thumbnail: `thumb_path` holds the
/// same key, so the cleanups that delete `path` and `thumb_path` need no special case.
pub fn voice_key(id: Uuid) -> String {
    let s = id.simple().to_string();
    format!("{}/{}/{id}.m4a", &s[0..2], &s[2..4])
}

/// `ab/cd/<uuid>.mp4` and `ab/cd/<uuid>_thumb.jpg`: a video, stored as uploaded, and its poster (made by the app).
pub fn video_keys(id: Uuid) -> (String, String) {
    image_keys(id, "mp4")
}

/// `ab/cd/<uuid>.bin`: a file of a `file` message, stored as uploaded, under a neutral extension whatever its
/// type. No thumbnail: `thumb_path` holds the same key, as for a voice recording.
pub fn file_key(id: Uuid) -> String {
    let s = id.simple().to_string();
    format!("{}/{}/{id}.bin", &s[0..2], &s[2..4])
}

pub struct LocalMediaStore {
    root: PathBuf,
}

impl LocalMediaStore {
    pub fn new(root: PathBuf) -> Self {
        Self { root }
    }

    fn path(&self, key: &str) -> anyhow::Result<PathBuf> {
        if key.contains("..") || key.starts_with('/') {
            anyhow::bail!("invalid media key");
        }
        Ok(self.root.join(key))
    }
}

#[async_trait]
impl MediaStore for LocalMediaStore {
    async fn put(&self, key: &str, bytes: Vec<u8>) -> anyhow::Result<()> {
        let path = self.path(key)?;
        if let Some(parent) = path.parent() {
            tokio::fs::create_dir_all(parent).await?;
        }
        // Write to a temp file then rename, so readers never see a partial file.
        let tmp = path.with_extension("tmp");
        tokio::fs::write(&tmp, bytes).await?;
        tokio::fs::rename(&tmp, &path).await?;
        Ok(())
    }

    async fn get(&self, key: &str) -> anyhow::Result<Vec<u8>> {
        Ok(tokio::fs::read(self.path(key)?).await?)
    }

    async fn delete(&self, key: &str) -> anyhow::Result<()> {
        match tokio::fs::remove_file(self.path(key)?).await {
            Err(e) if e.kind() != std::io::ErrorKind::NotFound => Err(e.into()),
            _ => Ok(()),
        }
    }

    async fn len(&self, key: &str) -> anyhow::Result<u64> {
        Ok(tokio::fs::metadata(self.path(key)?).await?.len())
    }

    async fn read_range(&self, key: &str, start: u64, len: u64) -> anyhow::Result<MediaReader> {
        use tokio::io::{AsyncReadExt, AsyncSeekExt};
        let mut file = tokio::fs::File::open(self.path(key)?).await?;
        file.seek(std::io::SeekFrom::Start(start)).await?;
        Ok(Box::pin(file.take(len)))
    }

    async fn temp_path(&self) -> anyhow::Result<PathBuf> {
        // Inside the media root: the final move is a rename on the same disk.
        let dir = self.root.join(".tmp");
        tokio::fs::create_dir_all(&dir).await?;
        Ok(dir.join(format!("{}.upload", Uuid::new_v4())))
    }

    async fn put_file(&self, key: &str, temp: &Path) -> anyhow::Result<()> {
        let path = self.path(key)?;
        if let Some(parent) = path.parent() {
            tokio::fs::create_dir_all(parent).await?;
        }
        tokio::fs::rename(temp, &path).await?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keys_fan_out_on_uuid_prefix() {
        let id = Uuid::parse_str("abcdef00-0000-4000-8000-000000000000").unwrap();
        let (full, thumb) = storage_keys(id);
        assert_eq!(full, format!("ab/cd/{id}.jpg"));
        assert_eq!(thumb, format!("ab/cd/{id}_thumb.jpg"));
        assert_eq!(image_keys(id, "webp"), (format!("ab/cd/{id}.webp"), format!("ab/cd/{id}_thumb.jpg")));
        assert_eq!(voice_key(id), format!("ab/cd/{id}.m4a"));
        assert_eq!(file_key(id), format!("ab/cd/{id}.bin"));
        assert_eq!(video_keys(id), (format!("ab/cd/{id}.mp4"), format!("ab/cd/{id}_thumb.jpg")));
    }

    #[tokio::test]
    async fn local_store_roundtrip_and_rejects_traversal() {
        let dir = tempfile::tempdir().unwrap();
        let store = LocalMediaStore::new(dir.path().to_path_buf());
        store.put("ab/cd/x.jpg", vec![1, 2, 3]).await.unwrap();
        assert_eq!(store.get("ab/cd/x.jpg").await.unwrap(), vec![1, 2, 3]);
        assert!(store.get("../etc/passwd").await.is_err());
    }

    #[tokio::test]
    async fn local_store_reads_ranges_and_moves_temp_files_in() {
        use tokio::io::AsyncReadExt;
        let dir = tempfile::tempdir().unwrap();
        let store = LocalMediaStore::new(dir.path().to_path_buf());
        let temp = store.temp_path().await.unwrap();
        tokio::fs::write(&temp, b"0123456789").await.unwrap();
        store.put_file("ab/cd/v.mp4", &temp).await.unwrap();
        assert!(!temp.exists());
        assert_eq!(store.len("ab/cd/v.mp4").await.unwrap(), 10);
        let mut part = Vec::new();
        store.read_range("ab/cd/v.mp4", 3, 4).await.unwrap().read_to_end(&mut part).await.unwrap();
        assert_eq!(part, b"3456");
        assert!(store.read_range("../x", 0, 1).await.is_err());
    }
}
