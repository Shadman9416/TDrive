package mobilebridge

import (
	"context"
	"net/http"

	readservice "TDrive/backend/services/read"
)

// FilesReader provides read-only access to folder contents and storage usage for a channel.
type FilesReader interface {
	FolderContentsContext(ctx context.Context, channelID int64, parentID string) (readservice.FileSystem, error)
	StorageUsed(channelID int64) (int64, error)
}

type filesFolderJSON struct {
	ID       string `json:"id"`
	Name     string `json:"name"`
	ParentID string `json:"parent_id"`
}

type filesFileJSON struct {
	MsgID         int64  `json:"msg_id"`
	Name          string `json:"name"`
	Size          int64  `json:"size"`
	ParentID      string `json:"parent_id"`
	UploadTime    int64  `json:"upload_time"`
	Encrypted     bool   `json:"encrypted"`
	PlaintextSize int64  `json:"plaintext_size"`
	Revision      int64  `json:"revision"`
}

type filesFolderContentsJSON struct {
	Folders []filesFolderJSON `json:"folders"`
	Files   []filesFileJSON   `json:"files"`
}

type filesStorageJSON struct {
	UsedBytes int64 `json:"used_bytes"`
}

// NewFilesMux returns an HTTP handler serving read-only /v1/files/* routes.
func NewFilesMux(r FilesReader, activeChannel func() int64) http.Handler {
	mux := http.NewServeMux()

	mux.HandleFunc("GET /v1/files/folder", withChannel(activeChannel, func(w http.ResponseWriter, req *http.Request, channelID int64) {
		ctx, cancel := context.WithTimeout(req.Context(), galleryRequestTimeout)
		defer cancel()

		parentID := normalizeFolderID(req.URL.Query().Get("parent"))
		fs, err := r.FolderContentsContext(ctx, channelID, parentID)
		if err != nil {
			writeAPIError(w, http.StatusInternalServerError, "internal error", "internal")
			return
		}

		folders := make([]filesFolderJSON, 0, len(fs.Folders))
		for _, f := range fs.Folders {
			folders = append(folders, filesFolderJSON{
				ID:       f.ID,
				Name:     f.Name,
				ParentID: f.ParentID,
			})
		}

		files := make([]filesFileJSON, 0, len(fs.Files))
		for _, f := range fs.Files {
			files = append(files, filesFileJSON{
				MsgID:         f.MsgID,
				Name:          f.Name,
				Size:          f.Size,
				ParentID:      f.ParentID,
				UploadTime:    f.UploadTime,
				Encrypted:     f.Encrypted,
				PlaintextSize: f.PlaintextSize,
				Revision:      f.Revision,
			})
		}

		writeEncodedJSON(w, http.StatusOK, filesFolderContentsJSON{
			Folders: folders,
			Files:   files,
		})
	}))

	mux.HandleFunc("GET /v1/files/storage", withChannel(activeChannel, func(w http.ResponseWriter, req *http.Request, channelID int64) {
		used, err := r.StorageUsed(channelID)
		if err != nil {
			writeAPIError(w, http.StatusInternalServerError, "internal error", "internal")
			return
		}

		writeEncodedJSON(w, http.StatusOK, filesStorageJSON{UsedBytes: used})
	}))

	return mux
}
