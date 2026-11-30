"""Air mouse: control the mouse with your hand through the laptop webcam.

Gestures (one hand, palm toward the camera):
  - Index finger up            -> move the cursor
  - Pinch thumb + index        -> left click (hold the pinch to drag)
  - Index + middle up, move    -> scroll up/down
Quit: press q in the camera window, or slam the real mouse into the top-left corner.

Install:  pip install mediapipe opencv-python pyautogui
Run:      python air_mouse.py   [--camera 1]  (use another index for a phone webcam like DroidCam/Iriun)
"""
import argparse, os, time, urllib.request

import cv2
import mediapipe as mp
import pyautogui
from mediapipe.tasks import python as mp_python
from mediapipe.tasks.python import vision

MODEL_URL = ("https://storage.googleapis.com/mediapipe-models/hand_landmarker/"
             "hand_landmarker/float16/1/hand_landmarker.task")
MODEL_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "hand_landmarker.task")

FRAME_MARGIN = 0.18   # use only the middle of the frame, so you don't need to reach the edges
SMOOTHING = 0.25      # 0..1, lower = smoother but slower cursor
PINCH_ON = 0.045      # thumb-index distance (normalized) to start a click
PINCH_OFF = 0.07      # distance to release (hysteresis stops flicker)
SCROLL_GAIN = 1500

pyautogui.FAILSAFE = True
pyautogui.PAUSE = 0


def ensure_model():
    if not os.path.exists(MODEL_PATH):
        print("Downloading hand model (~8 MB, one time)...")
        urllib.request.urlretrieve(MODEL_URL, MODEL_PATH)


def finger_up(lm, tip, pip):
    return lm[tip].y < lm[pip].y


def dist(a, b):
    return ((a.x - b.x) ** 2 + (a.y - b.y) ** 2) ** 0.5


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--camera", type=int, default=0)
    args = ap.parse_args()

    ensure_model()
    landmarker = vision.HandLandmarker.create_from_options(vision.HandLandmarkerOptions(
        base_options=mp_python.BaseOptions(model_asset_path=MODEL_PATH),
        running_mode=vision.RunningMode.VIDEO, num_hands=1,
        min_hand_detection_confidence=0.6, min_tracking_confidence=0.5))

    screen_w, screen_h = pyautogui.size()
    cap = cv2.VideoCapture(args.camera)
    cap.set(cv2.CAP_PROP_FRAME_WIDTH, 1280)
    cap.set(cv2.CAP_PROP_FRAME_HEIGHT, 720)

    cx, cy = pyautogui.position()
    pinching = False
    last_scroll_y = None
    t0 = time.monotonic()

    while True:
        ok, frame = cap.read()
        if not ok:
            print("No camera frame. Try --camera 1")
            break
        frame = cv2.flip(frame, 1)  # mirror, so moving right moves the cursor right
        rgb = cv2.cvtColor(frame, cv2.COLOR_BGR2RGB)
        result = landmarker.detect_for_video(
            mp.Image(image_format=mp.ImageFormat.SRGB, data=rgb),
            int((time.monotonic() - t0) * 1000))

        h, w = frame.shape[:2]
        m = FRAME_MARGIN
        cv2.rectangle(frame, (int(m * w), int(m * h)), (int((1 - m) * w), int((1 - m) * h)), (90, 200, 150), 2)
        mode = "no hand"

        if result.hand_landmarks:
            lm = result.hand_landmarks[0]
            index_up = finger_up(lm, 8, 6)
            middle_up = finger_up(lm, 12, 10)
            pinch_d = dist(lm[4], lm[8])

            if index_up and middle_up and pinch_d > PINCH_OFF:
                mode = "scroll"
                y = (lm[8].y + lm[12].y) / 2
                if last_scroll_y is not None:
                    pyautogui.scroll(int((last_scroll_y - y) * SCROLL_GAIN))
                last_scroll_y = y
            else:
                last_scroll_y = None
                mode = "move"
                # map the inner box of the frame to the full screen
                nx = min(max((lm[8].x - m) / (1 - 2 * m), 0), 1)
                ny = min(max((lm[8].y - m) / (1 - 2 * m), 0), 1)
                tx, ty = nx * screen_w, ny * screen_h
                cx += (tx - cx) * SMOOTHING
                cy += (ty - cy) * SMOOTHING
                pyautogui.moveTo(cx, cy)

                if not pinching and pinch_d < PINCH_ON:
                    pinching = True
                    pyautogui.mouseDown()
                elif pinching and pinch_d > PINCH_OFF:
                    pinching = False
                    pyautogui.mouseUp()
                if pinching:
                    mode = "click/drag"

            for p in lm:
                cv2.circle(frame, (int(p.x * w), int(p.y * h)), 3, (255, 255, 255), -1)
            cv2.circle(frame, (int(lm[8].x * w), int(lm[8].y * h)), 9, (90, 200, 150), -1)
        elif pinching:
            pinching = False
            pyautogui.mouseUp()

        cv2.putText(frame, mode, (20, 40), cv2.FONT_HERSHEY_SIMPLEX, 1, (90, 200, 150), 2)
        cv2.imshow("air mouse (q to quit)", frame)
        if cv2.waitKey(1) & 0xFF == ord("q"):
            break

    if pinching:
        pyautogui.mouseUp()
    cap.release()
    cv2.destroyAllWindows()


if __name__ == "__main__":
    main()
