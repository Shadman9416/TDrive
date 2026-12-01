package mobilebridge

import readservice "TDrive/backend/services/read"

// GalleryItem is the mobile bridge JSON representation of a gallery media item,
// matching the desktop app's wire shape.
type GalleryItem struct {
	Name          string `json:"name"`
	Size          int64  `json:"size"`
	TgMsgID       int    `json:"msg_id"`
	ParentID      string `json:"parent_id"`
	UploadTime    int64  `json:"upload_time"`
	UploaderID    int64  `json:"uploader_id"`
	Encrypted     bool   `json:"encrypted,omitempty"`
	PlaintextSize int64  `json:"plaintext_size,omitempty"`
	ContentMsgID  int64  `json:"content_msg_id"`
	ContentHash   string `json:"content_hash"`
	Revision      int64  `json:"revision"`
}

// GalleryPage is the mobile bridge JSON representation of a paged gallery response.
type GalleryPage struct {
	Generation   string        `json:"generation"`
	StartIndex   int           `json:"start_index"`
	AnchorOffset int           `json:"anchor_offset"`
	Items        []GalleryItem `json:"items"`
	NextCursor   string        `json:"next_cursor"`
}

func pageToWire(p readservice.GalleryPage) GalleryPage {
	items := make([]GalleryItem, len(p.Items))
	for i, f := range p.Items {
		items[i] = GalleryItem{
			Name:          f.Name,
			Size:          f.Size,
			TgMsgID:       int(f.MsgID),
			ParentID:      f.ParentID,
			UploadTime:    f.UploadTime,
			UploaderID:    f.UploaderID,
			Encrypted:     f.Encrypted,
			PlaintextSize: f.PlaintextSize,
			ContentMsgID:  f.ContentMsgID,
			ContentHash:   f.ContentHash,
			Revision:      f.Revision,
		}
	}
	return GalleryPage{
		Generation:   p.Generation,
		StartIndex:   p.StartIndex,
		AnchorOffset: p.AnchorOffset,
		Items:        items,
		NextCursor:   p.NextCursor,
	}
}
