package mobilebridge

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"time"

	"TDrive/backend/projection"
	fileservice "TDrive/backend/services/file"
)

const (
	trashRequestTimeout = 60 * time.Second
	maxTrashRequestBody = 64 << 10
)

// TrashBackend is the slice of file and folder services needed for Trash routes.
type TrashBackend interface {
	DeleteFile(ctx context.Context, channelID int64, msgID int64) error
	DeleteFolder(ctx context.Context, channelID int64, folderID string) error
	ListTrash(channelID int64) ([]fileservice.TrashListing, error)
	RestoreObject(ctx context.Context, channelID int64, objectID string) error
	PurgeObject(ctx context.Context, channelID int64, objectID string) error
}

type trashEntryJSON struct {
	ObjectID   string `json:"object_id"`
	Kind       string `json:"kind"`
	Name       string `json:"name"`
	ParentPath string `json:"parent_path"`
	Size       int64  `json:"size"`
	DeletedAt  int64  `json:"deleted_at"`
	PurgeAfter int64  `json:"purge_after"`
	Revision   int64  `json:"revision"`
	Encrypted  bool   `json:"encrypted"`
}

type trashListJSON struct {
	Items []trashEntryJSON `json:"items"`
}

type trashMoveRequest struct {
	FileIDs   []int64  `json:"file_ids"`
	FolderIDs []string `json:"folder_ids"`
}

type trashObjectRequest struct {
	ObjectID string `json:"object_id"`
}

// NewTrashMux returns an HTTP handler serving /v1/trash and /v1/trash/* routes.
func NewTrashMux(tb TrashBackend, activeChannel func() int64) http.Handler {
	mux := http.NewServeMux()

	mux.HandleFunc("GET /v1/trash", withChannel(activeChannel, func(w http.ResponseWriter, req *http.Request, channelID int64) {
		listings, err := tb.ListTrash(channelID)
		if err != nil {
			writeAPIError(w, http.StatusInternalServerError, "could not load trash", "internal")
			return
		}
		items := make([]trashEntryJSON, 0, len(listings))
		for _, l := range listings {
			items = append(items, trashEntryJSON{
				ObjectID:   l.ObjectID,
				Kind:       l.ObjectKind,
				Name:       l.OriginalName,
				ParentPath: l.ParentPath,
				Size:       l.Size,
				DeletedAt:  l.DeletedAt,
				PurgeAfter: l.PurgeAfter,
				Revision:   l.Revision,
				Encrypted:  l.Encrypted,
			})
		}
		writeEncodedJSON(w, http.StatusOK, trashListJSON{Items: items})
	}))

	mux.HandleFunc("POST /v1/trash/move", withChannel(activeChannel, func(w http.ResponseWriter, req *http.Request, channelID int64) {
		var body trashMoveRequest
		if !decodeTrashJSON(w, req, &body) {
			return
		}
		if len(body.FileIDs) == 0 && len(body.FolderIDs) == 0 {
			writeAPIError(w, http.StatusBadRequest, "no items specified", "bad_request")
			return
		}
		ctx, cancel := context.WithTimeout(req.Context(), trashRequestTimeout)
		defer cancel()

		trashed := 0
		for _, folderID := range body.FolderIDs {
			folderID = strings.TrimSpace(folderID)
			if folderID == "" {
				continue
			}
			if err := tb.DeleteFolder(ctx, channelID, folderID); err != nil {
				writeTrashError(w, err, "could not move folder to trash")
				return
			}
			trashed++
		}
		for _, msgID := range body.FileIDs {
			if msgID <= 0 {
				continue
			}
			if err := tb.DeleteFile(ctx, channelID, msgID); err != nil {
				writeTrashError(w, err, "could not move file to trash")
				return
			}
			trashed++
		}
		if trashed == 0 {
			writeAPIError(w, http.StatusBadRequest, "no valid items specified", "bad_request")
			return
		}
		writeEncodedJSON(w, http.StatusOK, map[string]int{"trashed": trashed})
	}))

	mux.HandleFunc("POST /v1/trash/restore", withChannel(activeChannel, func(w http.ResponseWriter, req *http.Request, channelID int64) {
		var body trashObjectRequest
		if !decodeTrashJSON(w, req, &body) {
			return
		}
		objectID := strings.TrimSpace(body.ObjectID)
		if objectID == "" {
			writeAPIError(w, http.StatusBadRequest, "object_id is required", "bad_request")
			return
		}
		ctx, cancel := context.WithTimeout(req.Context(), trashRequestTimeout)
		defer cancel()
		if err := tb.RestoreObject(ctx, channelID, objectID); err != nil {
			writeTrashError(w, err, "could not restore item")
			return
		}
		writeEncodedJSON(w, http.StatusOK, map[string]bool{"ok": true})
	}))

	mux.HandleFunc("POST /v1/trash/purge", withChannel(activeChannel, func(w http.ResponseWriter, req *http.Request, channelID int64) {
		var body trashObjectRequest
		if !decodeTrashJSON(w, req, &body) {
			return
		}
		objectID := strings.TrimSpace(body.ObjectID)
		if objectID == "" {
			writeAPIError(w, http.StatusBadRequest, "object_id is required", "bad_request")
			return
		}
		ctx, cancel := context.WithTimeout(req.Context(), trashRequestTimeout)
		defer cancel()
		if err := tb.PurgeObject(ctx, channelID, objectID); err != nil {
			writeTrashError(w, err, "could not delete item permanently")
			return
		}
		writeEncodedJSON(w, http.StatusOK, map[string]bool{"ok": true})
	}))

	mux.HandleFunc("POST /v1/trash/empty", withChannel(activeChannel, func(w http.ResponseWriter, req *http.Request, channelID int64) {
		listings, err := tb.ListTrash(channelID)
		if err != nil {
			writeAPIError(w, http.StatusInternalServerError, "could not load trash", "internal")
			return
		}
		ctx, cancel := context.WithTimeout(req.Context(), trashRequestTimeout)
		defer cancel()
		purged := 0
		for _, listing := range listings {
			if err := tb.PurgeObject(ctx, channelID, listing.ObjectID); err != nil &&
				!errors.Is(err, projection.ErrTrashEntryNotFound) {
				writeTrashError(w, err, "could not empty trash")
				return
			}
			purged++
		}
		writeEncodedJSON(w, http.StatusOK, map[string]int{"purged": purged})
	}))

	return mux
}

func decodeTrashJSON(w http.ResponseWriter, req *http.Request, dst any) bool {
	req.Body = http.MaxBytesReader(w, req.Body, maxTrashRequestBody)
	if err := json.NewDecoder(req.Body).Decode(dst); err != nil {
		writeAPIError(w, http.StatusBadRequest, "invalid request body", "bad_request")
		return false
	}
	return true
}

func writeTrashError(w http.ResponseWriter, err error, fallback string) {
	if errors.Is(err, projection.ErrTrashEntryNotFound) {
		writeAPIError(w, http.StatusNotFound, "item not found in trash", "not_found")
		return
	}
	msg := strings.ToLower(err.Error())
	switch {
	case strings.Contains(msg, "vault") || strings.Contains(msg, "encrypt") || strings.Contains(msg, "unlock"):
		writeAPIError(w, http.StatusForbidden, "unlock your vault before deleting encrypted items", "vault_locked")
	case strings.Contains(msg, "not found"):
		writeAPIError(w, http.StatusNotFound, "item not found", "not_found")
	case strings.Contains(msg, "permission") || strings.Contains(msg, "owner"):
		writeAPIError(w, http.StatusForbidden, "you do not have permission to delete this item", "forbidden")
	default:
		writeAPIError(w, http.StatusInternalServerError, fallback, "internal")
	}
}
